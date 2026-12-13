//! Native Omarchy integration. The theme switcher replaces `current/theme`
//! and writes `theme.name` and `theme.generation` next to it.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use notify::{EventKind, RecursiveMode, Watcher};
use serde_json::{Map, Value};

use super::{luminance, mix, normalize_hex};

pub(super) fn current_dir() -> Option<PathBuf> {
    if rex_client::in_snap() {
        return None;
    }
    let dir = match std::env::var_os("REX_COMMUNITY_OMARCHY_CURRENT") {
        Some(dir) => PathBuf::from(dir), // Use a fixture without changing the real desktop.
        None => PathBuf::from(std::env::var_os("HOME")?).join(".local/state/omarchy/current"),
    };
    dir.is_dir().then_some(dir)
}

pub(super) fn watch(dir: &Path, mut reload: impl FnMut()) {
    let (tx, rx) = std::sync::mpsc::channel::<notify::Result<notify::Event>>();
    let Ok(mut watcher) = notify::recommended_watcher(tx) else { return };
    if watcher.watch(dir, RecursiveMode::NonRecursive).is_err() {
        return;
    }
    for event in &rx {
        let relevant = event.is_ok_and(|e| {
            !matches!(e.kind, EventKind::Access(_)) // Reading these files must not trigger another read.
                && e.paths.iter().any(|p| {
                    p.file_name().is_some_and(|n| n == "theme" || n == "theme.name" || n == "theme.generation")
                })
        });
        if relevant {
            std::thread::sleep(Duration::from_millis(150));
            while rx.try_recv().is_ok() {}
            reload();
        }
    }
}

// The same ANSI order as Omarchy's Ghostty template.
const ANSI: [&str; 16] = [
    "background", "red", "green", "yellow", "blue", "magenta", "cyan", "foreground",
    "muted", "bright_red", "bright_green", "bright_yellow", "bright_blue", "bright_magenta", "bright_cyan",
    "bright_foreground",
];

const ALIASES: &[(&str, &str)] = &[
    ("background", "bg"), ("foreground", "fg"), ("dark_background", "dark_bg"),
    ("darker_background", "darker_bg"), ("lighter_background", "lighter_bg"),
    ("dark_foreground", "dark_fg"), ("bright_foreground", "bright_fg"), ("light_foreground", "light_fg"),
    ("magenta", "purple"), ("bright_magenta", "bright_purple"), ("selection", "selection_background"),
];

type ColorMap = HashMap<String, String>;

pub(super) struct Colors {
    raw: ColorMap,
    resolved: ColorMap,
    light_marker: bool,
}

impl Colors {
    pub(super) fn read(dir: &Path) -> Option<Self> {
        let file = dir.join("theme/colors.toml");
        let mut table = std::fs::read_to_string(&file).ok()?.parse::<toml::Table>().ok()?;
        let mut changed = false;
        let raw = table.iter_mut().filter_map(|(k, v)| {
            let raw = v.as_str()?;
            let normalized = normalize_hex(raw).unwrap_or_else(|| raw.to_owned());
            if normalized != raw {
                changed = true;
                *v = toml::Value::String(normalized.clone());
            }
            Some((k.clone(), normalized))
        }).collect();
        let light_marker = dir.join("theme/light.mode").is_file();
        // Omarchy's resolver expects six-digit hex. Give it a normalized
        // private copy when needed, without writing to the user's theme.
        let resolved = if changed {
            tempfile::tempdir().ok().and_then(|temp| {
                let copy = temp.path().join("colors.toml");
                std::fs::write(&copy, toml::to_string(&table).ok()?).ok()?;
                if light_marker {
                    std::fs::write(temp.path().join("light.mode"), "").ok()?;
                }
                resolve(&copy)
            })
        } else {
            resolve(&file)
        }.unwrap_or_default();
        let colors = Self { raw, resolved, light_marker };
        (colors.color("background").is_some() || colors.color("foreground").is_some()).then_some(colors)
    }

    fn defined(&self, key: &str) -> Option<String> {
        let get = |k: &str| self.raw.get(k).and_then(|v| normalize_hex(v));
        get(key)
            .or_else(|| ALIASES.iter().find(|(k, _)| *k == key).and_then(|(_, alias)| get(alias)))
            .or_else(|| ANSI.iter().position(|k| *k == key).and_then(|i| get(&format!("color{i}"))))
    }

    fn color(&self, key: &str) -> Option<String> {
        self.resolved.get(key).and_then(|v| normalize_hex(v)).or_else(|| self.defined(key))
    }

    pub(super) fn mode(&self) -> &'static str {
        let mode = [self.resolved.get("mode"), self.raw.get("mode"), self.raw.get("theme_type")];
        mode.into_iter().find_map(|value| match value.map(String::as_str) {
            Some("light") => Some("light"),
            Some("dark") => Some("dark"),
            _ => None,
        }).unwrap_or_else(|| {
            if self.light_marker || self.color("background").is_some_and(|bg| luminance(&bg) > 0.5) {
                "light"
            } else {
                "dark"
            }
        })
    }

    pub(super) fn apply(&self, tokens: &mut Map<String, Value>) {
        for (key, name) in [
            ("background", "background"), ("darkBackground", "dark_background"),
            ("darkerBackground", "darker_background"), ("lighterBackground", "lighter_background"),
            ("foreground", "foreground"), ("darkForeground", "dark_foreground"),
            ("lightForeground", "light_foreground"), ("brightForeground", "bright_foreground"),
            ("accent", "accent"), ("muted", "muted"), ("selection", "selection"),
            ("selectionForeground", "selection_foreground"),
        ] {
            let color = self.color(name).or_else(|| match name {
                "dark_background" => self.color("background").map(|bg| mix(&bg, "#000000", 0.25)),
                "bright_foreground" | "selection_foreground" => self.color("foreground"),
                "accent" => self.color("blue"),
                _ => None,
            });
            if let Some(color) = color {
                tokens.insert(key.into(), color.into());
            }
        }
        if let Some(palette) = tokens.get_mut("palette").and_then(Value::as_array_mut) {
            for (i, (entry, key)) in palette.iter_mut().zip(ANSI).enumerate() {
                let base = key.strip_prefix("bright_").unwrap_or(key);
                // Omarchy synthesizes colors for undefined hues, even when
                // it has no base hue. Keep legible Rex defaults in that case.
                if matches!(i, 1..=6 | 9..=14) && self.defined(key).is_none() && self.defined(base).is_none() {
                    continue;
                }
                if let Some(color) = self.color(key).or_else(|| self.color(base)) {
                    *entry = color.into();
                }
            }
        }
        tokens.remove("activeThemeId");
        tokens.remove("activeThemeName");
    }
}

fn resolve(file: &Path) -> Option<ColorMap> {
    let out = Command::new("omarchy-theme-color").arg("--file").arg(file).arg("--all").output().ok()?;
    out.status.success().then(|| {
        String::from_utf8_lossy(&out.stdout).lines().filter_map(|line| {
            let (key, value) = line.split_once('\t')?;
            Some((key.trim().into(), value.trim().into()))
        }).collect()
    })
}

pub(super) fn apply_desktop_settings(dir: &Path, tokens: &mut Map<String, Value>, active: bool) {
    if let Ok(name) = std::fs::read_to_string(dir.join("theme.name")) {
        tokens.insert("themeName".into(), name.trim().into());
    }
    if let Some(shell) = std::fs::read_to_string(dir.join("theme/shell.toml"))
        .ok().and_then(|s| s.parse::<toml::Table>().ok())
    {
        if active && let Some(border) = shell.get("hyprland").and_then(|t| t.get("active-border"))
            .and_then(toml::Value::as_str).and_then(border_color)
        {
            tokens.insert("accent".into(), border.into());
        }
        if let Some(controls) = shell.get("controls") {
            for (key, name, scale) in [("controlFill", "normal-fill-alpha", 1.0), ("controlBorder", "normal-border-alpha", 0.5)] {
                if let Some(alpha) = controls.get(name).and_then(toml::Value::as_float) {
                    tokens.insert(key.into(), (alpha * scale).into());
                }
            }
        }
        if let Some(size) = shell.get("font").and_then(|f| f.get("base-size")).and_then(toml::Value::as_integer) {
            tokens.insert("baseSize".into(), size.into());
        }
    }
    if let Ok(out) = Command::new("omarchy-font-current").output() && out.status.success() {
        let family = String::from_utf8_lossy(&out.stdout);
        if !family.trim().is_empty() {
            tokens.insert("monoFont".into(), family.trim().into());
        }
    }
}

fn border_color(border: &str) -> Option<String> {
    // Solid hex or the first stop in a Hyprland gradient.
    let stop = border.split_whitespace().next()?;
    normalize_hex(stop).or_else(|| {
        let value = stop.strip_prefix("rgba(").or_else(|| stop.strip_prefix("rgb("))?.strip_suffix(')')?;
        normalize_hex(&format!("#{value}"))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn legacy_partial_theme_keeps_missing_ansi_hues() {
        let colors = Colors {
            raw: [("bg".into(), "#fff".into()), ("color7".into(), "#222".into()),
                  ("purple".into(), "#a134a0".into())].into(),
            resolved: [("red".into(), "#222222".into()), ("bright_magenta".into(), "#ae4cae".into())].into(),
            light_marker: false,
        };
        assert_eq!(colors.mode(), "light");
        let mut tokens = json!({"palette": vec!["#ff0000"; 16]}).as_object().unwrap().clone();
        colors.apply(&mut tokens);
        assert_eq!(tokens["background"], "#ffffff");
        assert_eq!(tokens["foreground"], "#222222");
        assert_eq!(tokens["palette"][1], "#ff0000");
        assert_eq!(tokens["palette"][5], "#a134a0");
        assert_eq!(tokens["palette"][13], "#ae4cae");
    }

    #[test]
    fn reads_light_marker_and_normalizes_colors() {
        let dir = tempfile::tempdir().unwrap();
        let theme = dir.path().join("theme");
        std::fs::create_dir(&theme).unwrap();
        let text = "background = '#222'\nforeground = '#aBcDeF80'\n";
        std::fs::write(theme.join("colors.toml"), text).unwrap();
        std::fs::write(theme.join("light.mode"), "").unwrap();
        let colors = Colors::read(dir.path()).unwrap();
        assert_eq!(colors.mode(), "light");
        assert_eq!(colors.color("foreground").as_deref(), Some("#abcdef"));
        assert_eq!(std::fs::read_to_string(theme.join("colors.toml")).unwrap(), text);
        assert_eq!(border_color("rgba(7aa2f7ee) rgba(445566ff) 45deg").as_deref(), Some("#7aa2f7"));
    }
}
