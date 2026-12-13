//! Design tokens from Rex themes and the desktop: native Omarchy colors,
//! GNOME's interface font, Ghostty's font size, and Hyprland decorations.

mod omarchy;

use std::io::{BufRead, BufReader};
use std::path::PathBuf;
use std::pin::Pin;
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};

use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        #[qproperty(QString, tokens_json, cxx_name = "tokensJson")]
        /// All available built-in and custom themes as a JSON array.
        #[qproperty(QString, themes_json, cxx_name = "themesJson")]
        type Theme = super::ThemeRust;

        #[qinvokable]
        fn reload(self: Pin<&mut Theme>);
        /// Running under Hyprland, which draws no window decorations and
        /// manages windows itself: no window controls needed.
        #[qinvokable]
        #[cxx_name = "onHyprland"]
        fn on_hyprland(self: &Theme) -> bool;
        /// Apply all theme & appearance settings at once (JSON object).
        #[qinvokable]
        #[cxx_name = "setThemeConfig"]
        fn set_theme_config(self: Pin<&mut Theme>, config_json: &QString);
        /// Import a Ghostty or iTerm2 (.itermcolors) theme file; returns JSON {ok, id, name, appearance, error}.
        #[qinvokable]
        #[cxx_name = "importThemeFile"]
        fn import_theme_file(self: Pin<&mut Theme>, path_or_url: &QString) -> QString;
        /// Create a new custom theme cloned from `base_id`; returns JSON {ok, id, name, appearance, error}.
        #[qinvokable]
        #[cxx_name = "createCustomTheme"]
        fn create_custom_theme(self: Pin<&mut Theme>, name: &QString, base_id: &QString) -> QString;
        /// Delete a custom theme by id.
        #[qinvokable]
        #[cxx_name = "deleteCustomTheme"]
        fn delete_custom_theme(self: Pin<&mut Theme>, id: &QString) -> bool;
    }

    impl cxx_qt::Threading for Theme {}
    impl cxx_qt::Initialize for Theme {}
}

#[derive(Default)]
pub struct ThemeRust {
    tokens_json: QString,
    themes_json: QString,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PaletteTheme {
    id: String,
    name: String,
    appearance: String,
    background: String,
    foreground: String,
    cursor: String,
    cursor_text: String,
    selection_background: String,
    selection_foreground: String,
    ansi: Vec<String>,
    #[serde(default)]
    builtin: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct ThemeConfig {
    /// The desktop's light or dark preference, which "auto" follows.
    system_light: bool,
    follow_omarchy: bool,
    color_scheme: String,
    light_theme_id: String,
    dark_theme_id: String,
    tint_with_theme: bool,
    light_extended: bool,
    dark_extended: bool,
}

impl Default for ThemeConfig {
    fn default() -> Self {
        Self {
            system_light: false,
            follow_omarchy: true,
            color_scheme: "auto".into(),
            light_theme_id: "merino-light".into(),
            dark_theme_id: "merino-dark".into(),
            tint_with_theme: true,
            light_extended: true,
            dark_extended: true,
        }
    }
}

fn theme_config() -> &'static Mutex<ThemeConfig> {
    static CFG: OnceLock<Mutex<ThemeConfig>> = OnceLock::new();
    CFG.get_or_init(|| Mutex::new(ThemeConfig::default()))
}

fn builtin_themes() -> &'static [PaletteTheme] {
    static THEMES: OnceLock<Vec<PaletteTheme>> = OnceLock::new();
    THEMES.get_or_init(|| {
        let mut list: Vec<PaletteTheme> =
            serde_json::from_str(include_str!("../resources/themes.json")).unwrap_or_default();
        for t in &mut list {
            t.builtin = true;
        }
        list
    })
}

fn custom_themes_dir() -> Option<PathBuf> {
    xdg_config_home().map(|d| d.join("rex-community").join("themes"))
}

fn load_all_themes() -> Vec<PaletteTheme> {
    let mut out = builtin_themes().to_vec();
    if let Some(dir) = custom_themes_dir()
        && let Ok(entries) = std::fs::read_dir(&dir)
    {
        let mut custom = Vec::new();
        for entry in entries.flatten() {
            let p = entry.path();
            if p.extension().and_then(|s| s.to_str()) != Some("json") {
                continue;
            }
            if let Ok(raw) = std::fs::read_to_string(&p)
                && let Ok(mut theme) = serde_json::from_str::<PaletteTheme>(&raw)
                && theme.ansi.len() >= 16
            {
                theme.builtin = false;
                custom.push(theme);
            }
        }
        custom.sort_by_key(|a| a.name.to_lowercase());
        out.extend(custom);
    }
    out
}

fn themes_catalog_json() -> String {
    serde_json::to_string(&load_all_themes()).unwrap_or_else(|_| "[]".into())
}

impl cxx_qt::Initialize for qobject::Theme {
    fn initialize(mut self: Pin<&mut Self>) {
        self.as_mut().set_themes_json(QString::from(&themes_catalog_json()));
        // The first read stays on the Qt thread, so the first frame already
        // has the theme. Later ones run in the background.
        self.as_mut().reload_now();
        let qt = self.qt_thread();

        if let Some(dir) = omarchy::current_dir() {
            let qt = qt.clone();
            std::thread::spawn(move || omarchy::watch(&dir, || reload_from(&qt)));
        }

        // Hyprland config reloads change rounding, gaps and animations.
        std::thread::spawn(move || {
            let (Ok(runtime), Ok(sig)) =
                (std::env::var("XDG_RUNTIME_DIR"), std::env::var("HYPRLAND_INSTANCE_SIGNATURE"))
            else {
                return;
            };
            let path = PathBuf::from(runtime).join("hypr").join(sig).join(".socket2.sock");
            let Ok(stream) = std::os::unix::net::UnixStream::connect(path) else { return };
            for line in BufReader::new(stream).lines() {
                let Ok(line) = line else { break };
                if line.starts_with("configreloaded") {
                    reload_from(&qt);
                }
            }
        });
    }
}

/// Counts reads, so a slow one can't overwrite a newer one.
static READS: AtomicU64 = AtomicU64::new(0);

/// Read the tokens on this thread (not the Qt one: it reads files and runs
/// gsettings and hyprctl) and hand them to the Qt thread.
fn reload_from(qt: &cxx_qt::CxxQtThread<qobject::Theme>) {
    let read = READS.fetch_add(1, Ordering::SeqCst) + 1;
    let text = read_tokens().to_string();
    let _ = qt.queue(move |theme| {
        if READS.load(Ordering::SeqCst) == read {
            theme.apply(&text);
        }
    });
}

impl qobject::Theme {
    pub fn on_hyprland(&self) -> bool {
        std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some()
            || std::env::var("XDG_CURRENT_DESKTOP")
                .is_ok_and(|d| d.split(':').any(|d| d.eq_ignore_ascii_case("hyprland")))
    }

    pub fn set_theme_config(self: Pin<&mut Self>, config_json: &QString) {
        let Ok(v) = serde_json::from_str::<Value>(&config_json.to_string()) else {
            return;
        };
        let next = ThemeConfig {
            system_light: v["systemMode"].as_str() == Some("light"),
            follow_omarchy: v["followOmarchy"].as_bool().unwrap_or(true),
            color_scheme: match v["colorScheme"].as_str().unwrap_or("auto") {
                "light" => "light".into(),
                "dark" => "dark".into(),
                _ => "auto".into(),
            },
            light_theme_id: v["lightId"]
                .as_str()
                .filter(|s| !s.is_empty())
                .unwrap_or("merino-light")
                .to_string(),
            dark_theme_id: v["darkId"]
                .as_str()
                .filter(|s| !s.is_empty())
                .unwrap_or("merino-dark")
                .to_string(),
            tint_with_theme: v["tintWithTheme"].as_bool().unwrap_or(true),
            light_extended: v["lightExtended"].as_bool().unwrap_or(true),
            dark_extended: v["darkExtended"].as_bool().unwrap_or(true),
        };
        let changed = {
            let mut cfg = theme_config().lock().unwrap();
            let diff = *cfg != next;
            *cfg = next;
            diff
        };
        if changed {
            self.reload_now();
        }
    }

    pub fn import_theme_file(mut self: Pin<&mut Self>, path_or_url: &QString) -> QString {
        let path = decode_theme_path(&path_or_url.to_string());
        match import_theme_from_path(&path) {
            Ok(theme) => {
                self.as_mut().set_themes_json(QString::from(&themes_catalog_json()));
                QString::from(
                    &json!({
                        "ok": true,
                        "id": theme.id,
                        "name": theme.name,
                        "appearance": theme.appearance,
                    })
                    .to_string(),
                )
            }
            Err(err) => QString::from(&json!({ "ok": false, "error": err }).to_string()),
        }
    }

    pub fn create_custom_theme(mut self: Pin<&mut Self>, name: &QString, base_id: &QString) -> QString {
        let name = name.to_string().trim().to_string();
        if name.is_empty() {
            return QString::from(&json!({ "ok": false, "error": "Enter a theme name." }).to_string());
        }
        let base_id = base_id.to_string();
        let all = load_all_themes();
        let base = all
            .iter()
            .find(|t| t.id == base_id)
            .or_else(|| all.iter().find(|t| t.id == "merino-dark"))
            .cloned();
        let Some(mut theme) = base else {
            return QString::from(&json!({ "ok": false, "error": "No base theme found." }).to_string());
        };
        theme.id = unique_custom_id(&name);
        theme.name = name;
        theme.builtin = false;
        match save_custom_theme(&theme) {
            Ok(()) => {
                self.as_mut().set_themes_json(QString::from(&themes_catalog_json()));
                QString::from(
                    &json!({
                        "ok": true,
                        "id": theme.id,
                        "name": theme.name,
                        "appearance": theme.appearance,
                    })
                    .to_string(),
                )
            }
            Err(err) => QString::from(&json!({ "ok": false, "error": err }).to_string()),
        }
    }

    pub fn delete_custom_theme(mut self: Pin<&mut Self>, id: &QString) -> bool {
        let id = id.to_string();
        if id.is_empty() || id.contains(['/', '\\', '.']) {
            return false;
        }
        let Some(dir) = custom_themes_dir() else { return false };
        let path = dir.join(format!("{id}.json"));
        if std::fs::remove_file(path).is_ok() {
            self.as_mut().set_themes_json(QString::from(&themes_catalog_json()));
            self.reload_now();
            true
        } else {
            false
        }
    }

    /// Re-read the theme in the background.
    pub fn reload(self: Pin<&mut Self>) {
        let qt = self.qt_thread();
        std::thread::spawn(move || reload_from(&qt));
    }

    fn reload_now(self: Pin<&mut Self>) {
        READS.fetch_add(1, Ordering::SeqCst);
        let text = read_tokens().to_string();
        self.apply(&text);
    }

    fn apply(self: Pin<&mut Self>, text: &str) {
        let text = QString::from(text);
        if self.rust().tokens_json != text {
            self.set_tokens_json(text);
        }
    }
}

fn slugify_theme_name(name: &str) -> String {
    let mut slug = String::new();
    let mut dash = false;
    for c in name.trim().chars() {
        if c.is_ascii_alphanumeric() {
            if dash && !slug.is_empty() {
                slug.push('-');
            }
            dash = false;
            slug.push(c.to_ascii_lowercase());
        } else if !slug.is_empty() {
            dash = true;
        }
    }
    if slug.is_empty() { "custom-theme".into() } else { slug }
}

fn unique_custom_id(name: &str) -> String {
    let base = format!("custom-{}", slugify_theme_name(name));
    let Some(dir) = custom_themes_dir() else { return base };
    if !dir.join(format!("{base}.json")).exists() {
        return base;
    }
    for i in 2..1000 {
        let candidate = format!("{base}-{i}");
        if !dir.join(format!("{candidate}.json")).exists() {
            return candidate;
        }
    }
    base
}

fn save_custom_theme(theme: &PaletteTheme) -> Result<(), String> {
    let dir = custom_themes_dir().ok_or_else(|| "Cannot determine config directory.".to_string())?;
    std::fs::create_dir_all(&dir).map_err(|e| format!("Could not create themes directory: {e}"))?;
    let path = dir.join(format!("{}.json", theme.id));
    let text = serde_json::to_string_pretty(theme).map_err(|e| format!("Failed to serialize theme: {e}"))?;
    std::fs::write(path, text).map_err(|e| format!("Could not save theme file: {e}"))
}

fn parse_ghostty_theme_file(text: &str, name: &str) -> Result<PaletteTheme, String> {
    let mut bg = None;
    let mut fg = None;
    let mut cursor = None;
    let mut cursor_text = None;
    let mut sel_bg = None;
    let mut sel_fg = None;
    let mut ansi: [Option<String>; 16] = Default::default();

    for line in text.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let Some((k, v)) = line.split_once('=') else { continue };
        let key = k.trim();
        let val = unquote_ghostty(v.trim());
        let hex = |s: &str| {
            let s = s.trim();
            if s.starts_with('#') {
                normalize_hex(s)
            } else {
                normalize_hex(&format!("#{s}"))
            }
        };
        match key {
            "background" => bg = hex(val),
            "foreground" => fg = hex(val),
            "cursor-color" => cursor = hex(val),
            "cursor-text" => cursor_text = hex(val),
            "selection-background" => sel_bg = hex(val),
            "selection-foreground" => sel_fg = hex(val),
            "palette" => {
                if let Some((idx, col)) = val.split_once('=')
                    && let Ok(i) = idx.trim().parse::<usize>()
                    && i < 16
                {
                    ansi[i] = hex(col);
                }
            }
            _ => {}
        }
    }

    let background = bg.ok_or_else(|| "Theme file is missing a background color.".to_string())?;
    let foreground = fg.ok_or_else(|| "Theme file is missing a foreground color.".to_string())?;
    let appearance = if luminance(&background) >= 0.45 { "light" } else { "dark" };
    let fallback_id = if appearance == "light" { "merino-light" } else { "merino-dark" };
    let fallback = builtin_themes().iter().find(|t| t.id == fallback_id);
    let palette: Vec<String> = (0..16)
        .map(|i| {
            ansi[i]
                .clone()
                .or_else(|| fallback.and_then(|f| f.ansi.get(i).cloned()))
                .unwrap_or_else(|| if i == 0 { background.clone() } else { foreground.clone() })
        })
        .collect();
    Ok(PaletteTheme {
        id: unique_custom_id(name),
        name: name.to_string(),
        appearance: appearance.into(),
        cursor: cursor.unwrap_or_else(|| foreground.clone()),
        cursor_text: cursor_text.unwrap_or_else(|| background.clone()),
        selection_background: sel_bg.unwrap_or_else(|| mix(&background, &foreground, 0.22)),
        selection_foreground: sel_fg.unwrap_or_else(|| foreground.clone()),
        background,
        foreground,
        ansi: palette,
        builtin: false,
    })
}

fn parse_itermcolors_file(text: &str, name: &str) -> Result<PaletteTheme, String> {
    // Minimal plist <key>Name</key><dict>...</dict> reader for .itermcolors XML.
    fn extract_color(dict: &str) -> Option<String> {
        let mut r = None;
        let mut g = None;
        let mut b = None;
        let mut rest = dict;
        while let Some(ks) = rest.find("<key>") {
            let after_ks = &rest[ks + 5..];
            let Some(ke) = after_ks.find("</key>") else { break };
            let key = after_ks[..ke].trim();
            rest = &after_ks[ke + 6..];
            let Some(rs) = rest.find("<real>") else { continue };
            let after_rs = &rest[rs + 6..];
            let Some(re) = after_rs.find("</real>") else { break };
            if let Ok(v) = after_rs[..re].trim().parse::<f64>() {
                let byte = (v.clamp(0.0, 1.0) * 255.0).round() as u8;
                match key {
                    "Red Component" => r = Some(byte),
                    "Green Component" => g = Some(byte),
                    "Blue Component" => b = Some(byte),
                    _ => {}
                }
            }
            rest = &after_rs[re + 7..];
        }
        Some(format!("#{:02x}{:02x}{:02x}", r?, g?, b?))
    }

    let mut colors = std::collections::HashMap::new();
    let mut rest = text;
    while let Some(ks) = rest.find("<key>") {
        let after_ks = &rest[ks + 5..];
        let Some(ke) = after_ks.find("</key>") else { break };
        let key = after_ks[..ke].trim();
        let after_key = &after_ks[ke + 6..];
        if let Some(ds) = after_key.find("<dict>") {
            // Only match when <dict> immediately follows this key (skip nested component keys).
            if after_key[..ds].trim().is_empty() {
                let after_ds = &after_key[ds + 6..];
                if let Some(de) = after_ds.find("</dict>") {
                    if let Some(hex) = extract_color(&after_ds[..de]) {
                        colors.insert(key.to_string(), hex);
                    }
                    rest = &after_ds[de + 7..];
                    continue;
                }
            }
        }
        rest = after_key;
    }

    let background = colors.get("Background Color").cloned().ok_or_else(|| "iTerm theme is missing Background Color.".to_string())?;
    let foreground = colors.get("Foreground Color").cloned().ok_or_else(|| "iTerm theme is missing Foreground Color.".to_string())?;
    let appearance = if luminance(&background) >= 0.45 { "light" } else { "dark" };
    let fallback_id = if appearance == "light" { "merino-light" } else { "merino-dark" };
    let fallback = builtin_themes().iter().find(|t| t.id == fallback_id);
    let ansi: Vec<String> = (0..16)
        .map(|i| {
            colors
                .get(&format!("Ansi {i} Color"))
                .cloned()
                .or_else(|| fallback.and_then(|f| f.ansi.get(i).cloned()))
                .unwrap_or_else(|| if i == 0 { background.clone() } else { foreground.clone() })
        })
        .collect();
    Ok(PaletteTheme {
        id: unique_custom_id(name),
        name: name.to_string(),
        appearance: appearance.into(),
        cursor: colors.get("Cursor Color").cloned().unwrap_or_else(|| foreground.clone()),
        cursor_text: colors.get("Cursor Text Color").cloned().unwrap_or_else(|| background.clone()),
        selection_background: colors.get("Selection Color").cloned().unwrap_or_else(|| mix(&background, &foreground, 0.22)),
        selection_foreground: colors.get("Selected Text Color").cloned().unwrap_or_else(|| foreground.clone()),
        background,
        foreground,
        ansi,
        builtin: false,
    })
}

fn decode_theme_path(raw: &str) -> PathBuf {
    let trimmed = raw.trim();
    if let Some(rest) = trimmed.strip_prefix("file://") {
        let path_part = rest.strip_prefix("localhost").unwrap_or(rest);
        let decoded = percent_decode_path(path_part);
        return PathBuf::from(decoded);
    }
    PathBuf::from(trimmed)
}

fn percent_decode_path(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        let hex = |c: u8| (c as char).to_digit(16);
        if b[i] == b'%'
            && i + 2 < b.len()
            && let (Some(h), Some(l)) = (hex(b[i + 1]), hex(b[i + 2]))
        {
            out.push((h * 16 + l) as u8);
            i += 3;
            continue;
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8(out).unwrap_or_else(|_| s.to_string())
}

fn import_theme_from_path(path: &std::path::Path) -> Result<PaletteTheme, String> {
    let text = std::fs::read_to_string(path).map_err(|e| format!("Could not read theme file: {e}"))?;
    let stem = path
        .file_stem()
        .and_then(|s| s.to_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("Imported Theme");
    let theme = if text.contains("<plist") || path.extension().and_then(|s| s.to_str()) == Some("itermcolors") {
        parse_itermcolors_file(&text, stem)?
    } else {
        parse_ghostty_theme_file(&text, stem)?
    };
    save_custom_theme(&theme)?;
    Ok(theme)
}

pub(crate) fn xdg_config_home() -> Option<PathBuf> {
    if let Some(dir) = std::env::var_os("XDG_CONFIG_HOME").filter(|v| !v.is_empty()) {
        return Some(PathBuf::from(dir));
    }
    std::env::var_os("HOME").filter(|v| !v.is_empty()).map(|h| PathBuf::from(h).join(".config"))
}

fn unquote_ghostty(raw: &str) -> &str {
    // Ghostty strips a matching outer pair of double quotes without
    // interpreting backslash escapes inside them.
    raw.strip_prefix('"').and_then(|s| s.strip_suffix('"')).unwrap_or(raw)
}

/// Strip `_` separators only when they sit between digits of `radix`.
fn strip_digit_underscores(s: &str, radix: u32) -> Option<String> {
    let bytes = s.as_bytes();
    let mut out = String::with_capacity(s.len());
    for (i, &b) in bytes.iter().enumerate() {
        if b == b'_' {
            let prev = i.checked_sub(1).and_then(|j| bytes.get(j)).is_some_and(|&c| (c as char).is_digit(radix));
            let next = bytes.get(i + 1).is_some_and(|&c| (c as char).is_digit(radix));
            if !prev || !next {
                return None;
            }
        } else {
            out.push(b as char);
        }
    }
    Some(out)
}

/// Scale `val` by `2^exp` in bounded steps so large exponents do not overflow
/// or underflow intermediate powers of two.
fn scale_pow2(mut val: f64, mut exp: i64) -> f64 {
    if val == 0.0 {
        return val;
    }
    while exp > 512 {
        val *= 2.0_f64.powi(512);
        if !val.is_finite() {
            return val;
        }
        exp -= 512;
    }
    while exp < -512 {
        val *= 2.0_f64.powi(-512);
        if val == 0.0 {
            return val;
        }
        exp += 512;
    }
    val * 2.0_f64.powi(exp as i32)
}

/// Parse Ghostty's Zig `std.fmt.parseFloat` syntax (decimal or `0x`/`0X` hex
/// floats with optional `_` digit separators and `p`/`P` binary exponents).
fn parse_ghostty_float(s: &str) -> Option<f64> {
    if s.is_empty() || s.bytes().any(|b| b.is_ascii_whitespace()) {
        return None;
    }
    let (neg, rest) = match s.as_bytes().first() {
        Some(b'+') => (false, &s[1..]),
        Some(b'-') => (true, &s[1..]),
        _ => (false, s),
    };
    if matches!(rest.as_bytes().first(), Some(b'+' | b'-')) {
        return None;
    }
    if let Some(hex) = rest.strip_prefix("0x").or_else(|| rest.strip_prefix("0X")) {
        let (mantissa, exp) = match hex.find(['p', 'P']) {
            Some(i) => {
                let exp_raw = &hex[i + 1..];
                let (exp_neg, exp_digits) = match exp_raw.as_bytes().first() {
                    Some(b'+') => (false, &exp_raw[1..]),
                    Some(b'-') => (true, &exp_raw[1..]),
                    _ => (false, exp_raw),
                };
                let cleaned = strip_digit_underscores(exp_digits, 10)?;
                if cleaned.is_empty() || !cleaned.bytes().all(|b| b.is_ascii_digit()) {
                    return None;
                }
                let mag: i64 = cleaned.parse().ok()?;
                (&hex[..i], if exp_neg { mag.checked_neg()? } else { mag })
            }
            None => (hex, 0),
        };
        let (int_raw, frac_raw) = match mantissa.split_once('.') {
            Some((a, b)) if !b.contains('.') => (a, b),
            Some(_) => return None,
            None => (mantissa, ""),
        };
        let int_clean = strip_digit_underscores(int_raw, 16)?;
        let frac_clean = strip_digit_underscores(frac_raw, 16)?;
        if (int_clean.is_empty() && frac_clean.is_empty())
            || !int_clean.bytes().all(|b| b.is_ascii_hexdigit())
            || !frac_clean.bytes().all(|b| b.is_ascii_hexdigit())
        {
            return None;
        }
        // Keep up to 15 significant hex digits (60 bits > f64's 53-bit significand)
        // and fold remaining integer digits or leading fractional zeros into the
        // binary exponent so huge mantissas with offsetting `p` exponents don't overflow.
        let mut sig: u64 = 0;
        let mut kept = 0usize;
        let mut bit_exp: i64 = exp;
        for c in int_clean.chars() {
            let d = u64::from(c.to_digit(16)?);
            if kept == 0 {
                if d != 0 {
                    sig = d;
                    kept = 1;
                }
            } else if kept < 15 {
                sig = (sig << 4) | d;
                kept += 1;
            } else {
                bit_exp = bit_exp.saturating_add(4);
            }
        }
        for c in frac_clean.chars() {
            let d = u64::from(c.to_digit(16)?);
            if kept == 0 {
                bit_exp = bit_exp.saturating_sub(4);
                if d != 0 {
                    sig = d;
                    kept = 1;
                }
            } else if kept < 15 {
                sig = (sig << 4) | d;
                kept += 1;
                bit_exp = bit_exp.saturating_sub(4);
            }
        }
        let scaled = if kept == 0 { 0.0 } else { scale_pow2(sig as f64, bit_exp) };
        return Some(if neg { -scaled } else { scaled });
    }
    let cleaned = strip_digit_underscores(rest, 10)?;
    let val: f64 = cleaned.parse().ok()?;
    Some(if neg { -val } else { val })
}

fn resolve_ghostty_include(base_dir: &std::path::Path, spec: &str) -> Option<PathBuf> {
    resolve_ghostty_include_with_home(base_dir, spec, std::env::var_os("HOME").as_deref())
}

fn resolve_ghostty_include_with_home(
    base_dir: &std::path::Path,
    spec: &str,
    home: Option<&std::ffi::OsStr>,
) -> Option<PathBuf> {
    let trimmed = spec.trim();
    // Ghostty allows optional `?` before quotes (`?" path "`) or inside
    // quotes (`"? path "`), preserving whitespace inside quotes and after `?`.
    let (after_q, had_outer_q) = match trimmed.strip_prefix('?') {
        Some(rest) => (rest, true),
        None => (trimmed, false),
    };
    let unquoted = unquote_ghostty(after_q);
    let path_str = if had_outer_q {
        unquoted
    } else {
        unquoted.strip_prefix('?').unwrap_or(unquoted)
    };
    if path_str.is_empty() {
        return None;
    }
    if let Some(rest) = path_str.strip_prefix("~/") {
        let mut expanded = home.filter(|h| !h.is_empty())?.to_os_string();
        expanded.push("/");
        expanded.push(rest);
        return Some(PathBuf::from(expanded));
    }
    let p = PathBuf::from(path_str);
    if p.is_absolute() {
        // Ghostty keeps absolute include paths as spelled (preserving symlink
        // aliases for both nested relative base dirs and duplicate detection).
        Some(p)
    } else {
        // Relative includes follow symlinks via realpath so nested relative
        // includes resolve from the target file's directory and `./a` matches `a`.
        let joined = base_dir.join(p);
        Some(std::fs::canonicalize(&joined).unwrap_or(joined))
    }
}

fn parse_ghostty_file(path: &std::path::Path, points: &mut Option<f64>, includes: &mut Vec<PathBuf>) {
    let Ok(raw) = std::fs::read_to_string(path) else { return };
    let cfg = raw.strip_prefix('\u{feff}').unwrap_or(&raw);
    let base_dir = path.parent().unwrap_or_else(|| std::path::Path::new("."));
    for line in cfg.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let Some((key, val)) = line.split_once('=') else { continue };
        let key = key.trim();
        let val = val.trim();
        match key {
            "font-size" => {
                let unquoted = unquote_ghostty(val);
                if unquoted.is_empty() {
                    *points = None;
                } else if let Some(p) = parse_ghostty_float(unquoted)
                    && p.is_finite()
                    && p > 0.0
                {
                    *points = Some(p);
                }
            }
            "config-file" => {
                if unquote_ghostty(val).is_empty() {
                    includes.clear();
                } else if let Some(inc) = resolve_ghostty_include(base_dir, val) {
                    includes.push(inc);
                }
            }
            _ => {}
        }
    }
}

/// Ghostty's configured `font-size` (points -> px), following Ghostty's load
/// order: `config`, then `config.ghostty`, then walking a single indexed
/// `config-file` queue where nested includes append to the end, empty
/// `config-file =` clears the queue, duplicate expanded paths are skipped once
/// loaded, and empty `font-size =` resets to default.
fn ghostty_font_size_px(config_dir: &std::path::Path) -> Option<i64> {
    let dir = config_dir.join("ghostty");
    let mut points = None;
    let mut includes = Vec::new();
    for name in ["config", "config.ghostty"] {
        let path = dir.join(name);
        if path.is_file() {
            parse_ghostty_file(&path, &mut points, &mut includes);
        }
    }
    // Deduplicate only files visited through the include queue, using the raw
    // OsString spelling so `/a/./b` stays distinct from `/a/b` as in Ghostty 1.4.
    let mut loaded = std::collections::HashSet::<std::ffi::OsString>::new();
    let mut i = 0;
    let mut budget = 64usize;
    while i < includes.len() && budget > 0 {
        let path = includes[i].clone();
        if path.is_file() && loaded.insert(path.as_os_str().to_os_string()) {
            budget -= 1;
            parse_ghostty_file(&path, &mut points, &mut includes);
        }
        i += 1;
    }
    points.map(|p| (p * 4.0 / 3.0).round().clamp(7.0, 200.0) as i64)
}

fn hypr_option(name: &str) -> Option<Value> {
    let out = Command::new("hyprctl").args(["getoption", name, "-j"]).output().ok()?;
    if !out.status.success() {
        return None;
    }
    serde_json::from_slice(&out.stdout).ok()
}

fn on_gnome() -> bool {
    std::env::var("XDG_CURRENT_DESKTOP")
        .is_ok_and(|d| d.split(':').any(|d| d.eq_ignore_ascii_case("gnome")))
}

/// GNOME's interface font family (org.gnome.desktop.interface font-name),
/// or None off GNOME or when gsettings can't tell us.
fn gnome_ui_font() -> Option<String> {
    if !on_gnome() {
        return None;
    }
    let out = Command::new("gsettings")
        .args(["get", "org.gnome.desktop.interface", "font-name"])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    pango_font_family(&String::from_utf8_lossy(&out.stdout))
}

/// The first family in a Pango font description as printed by gsettings,
/// e.g. "'SF Pro Text Bold Italic 11'" -> "SF Pro Text". Pango puts style,
/// weight, stretch and size words after the family list.
fn pango_font_family(desc: &str) -> Option<String> {
    const STYLE_WORDS: &[&str] = &[
        "normal", "regular", "book", "roman", "italic", "oblique", "small-caps",
        "thin", "hairline", "ultra-light", "ultralight", "extra-light", "extralight",
        "light", "semi-light", "semilight", "demi-light", "demilight", "medium",
        "semi-bold", "semibold", "demi-bold", "demibold", "bold", "ultra-bold",
        "ultrabold", "extra-bold", "extrabold", "heavy", "black", "ultra-heavy",
        "ultraheavy", "ultra-black", "ultrablack",
        "ultra-condensed", "extra-condensed", "condensed", "semi-condensed",
        "semi-expanded", "expanded", "extra-expanded", "ultra-expanded",
    ];
    let desc = desc.trim().trim_matches(|c| c == '\'' || c == '"').trim();
    let mut words: Vec<&str> = desc.split_whitespace().collect();
    if words.last().is_some_and(|w| w.trim_end_matches("px").parse::<f64>().is_ok()) {
        words.pop();
    }
    while words.len() > 1 && words.last().is_some_and(|w| STYLE_WORDS.iter().any(|s| s.eq_ignore_ascii_case(w))) {
        words.pop();
    }
    let family = words.join(" ");
    let first = family.split(',').next().unwrap_or("").trim();
    (!first.is_empty()).then(|| first.to_string())
}

/// Tokens as one JSON object for QML. The defaults are our own dark theme,
/// tuned to sit where Rex's does: a near-black window with slightly lighter
/// pane cards. The chosen theme replaces them.
fn read_tokens() -> Value {
    let mut t = json!({
        "mode": "dark",
        "background": "#0e1116", "darkBackground": "#0a0d12", "darkerBackground": "#07090d",
        "lighterBackground": "#1e2023",
        "foreground": "#e7edf3", "darkForeground": "#8b9096", "lightForeground": "#d4dae0",
        "brightForeground": "#f4f7fa",
        "accent": "#3262c0", "muted": "#4a4e55", "selection": "#2b3a55",
        "palette": ["#1b1e23", "#ef6b73", "#8fcf7a", "#e8c46c", "#6ea2f7", "#c08cf0", "#62c7d9", "#d4dae0",
                    "#4a4e55", "#ff8b92", "#a7e08f", "#f3d58a", "#8db8ff", "#d4a8f7", "#86dbe9", "#f4f7fa"],
        "radius": 10, "hyprRadius": 0, "roundingPower": 2.0, "gaps": 8, "borderSize": 1,
        "reduceMotion": false,
        "uiFont": "Adwaita Sans", "monoFont": "monospace", "monoSize": 13, "baseSize": 12,
        "controlFill": 0.05, "controlBorder": 0.12,
    });
    let obj = t.as_object_mut().unwrap();

    let cfg = theme_config().lock().unwrap().clone();
    let omarchy = omarchy::current_dir();
    let colors = omarchy.as_deref().and_then(omarchy::Colors::read);
    let follow = cfg.follow_omarchy && cfg.color_scheme == "auto";
    let active = colors.as_ref().filter(|_| follow);
    obj.insert("omarchyAvailable".into(), omarchy.is_some().into());
    obj.insert("omarchy".into(), active.is_some().into());
    // Use Rex defaults for any tokens missing from the current Omarchy theme.
    {
        let dark_or_light = if cfg.system_light { "light" } else { "dark" };
        let effective_mode = match cfg.color_scheme.as_str() {
            mode @ ("light" | "dark") => mode,
            _ => colors.as_ref().map(omarchy::Colors::mode).unwrap_or(dark_or_light),
        };
        let (target_id, fallback_id) = if effective_mode == "light" {
            (&cfg.light_theme_id, "merino-light")
        } else {
            (&cfg.dark_theme_id, "merino-dark")
        };
        let all = load_all_themes();
        let id = if active.is_some() { fallback_id } else { target_id };
        if let Some(chosen) = all.iter().find(|t| t.id == id).or_else(|| all.iter().find(|t| t.id == fallback_id)) {
            let is_light = chosen.appearance == "light";
            let chrome_bg = if is_light {
                mix(&chosen.background, &chosen.foreground, 0.055)
            } else {
                mix(&chosen.background, "#000000", 0.30)
            };
            let accent = chosen.ansi.get(4).cloned().unwrap_or_else(|| "#3262c0".into());
            obj.insert("mode".into(), chosen.appearance.clone().into());
            obj.insert("activeThemeId".into(), chosen.id.clone().into());
            obj.insert("activeThemeName".into(), chosen.name.clone().into());
            obj.insert("background".into(), chosen.background.clone().into());
            obj.insert("darkBackground".into(), chrome_bg.into());
            obj.insert("foreground".into(), chosen.foreground.clone().into());
            obj.insert("brightForeground".into(), chosen.cursor.clone().into());
            obj.insert("selection".into(), chosen.selection_background.clone().into());
            obj.insert("selectionForeground".into(), chosen.selection_foreground.clone().into());
            obj.insert("accent".into(), accent.into());
            obj.insert("palette".into(), chosen.ansi.iter().map(|c| Value::from(c.as_str())).collect::<Vec<_>>().into());
        }
    }

    if let Some(colors) = active {
        colors.apply(obj);
    }
    if let Some(dir) = &omarchy {
        omarchy::apply_desktop_settings(dir, obj, active.is_some());
    }

    // When "Tint with theme" is off, keep UI surfaces neutral while terminals
    // retain the active theme's palette and background.
    let term_bg = obj["background"].as_str().unwrap_or("#0e1116").to_string();
    let term_fg = obj["foreground"].as_str().unwrap_or("#e7edf3").to_string();
    let use_extended = if obj["mode"].as_str() == Some("light") { cfg.light_extended } else { cfg.dark_extended };
    obj.insert("useExtendedPalette".into(), use_extended.into());
    obj.insert("terminalBackground".into(), term_bg.clone().into());
    obj.insert("terminalForeground".into(), term_fg.clone().into());
    if !cfg.tint_with_theme {
        if obj["mode"].as_str() == Some("light") {
            obj.insert("background".into(), "#f6f7f9".into());
            obj.insert("darkBackground".into(), "#eceef2".into());
            obj.insert("foreground".into(), "#1b1f24".into());
        } else {
            obj.insert("background".into(), "#14161a".into());
            obj.insert("darkBackground".into(), "#0c0d10".into());
            obj.insert("foreground".into(), "#e7edf3".into());
        }
    }

    // Match the terminal size the user already picked in Ghostty (points -> px),
    // following XDG_CONFIG_HOME.
    if let Some(px) = xdg_config_home().and_then(|dir| ghostty_font_size_px(&dir)) {
        obj.insert("monoSize".into(), px.into());
    }

    // On GNOME, use the interface font picked in Settings/Tweaks.
    if let Some(family) = gnome_ui_font() {
        obj.insert("uiFont".into(), family.into());
    }

    // Hyprland's own look, when running under it.
    if let Some(v) = hypr_option("decoration:rounding").and_then(|v| v["int"].as_i64()) {
        obj.insert("hyprRadius".into(), v.into());
    }
    if let Some(v) = hypr_option("decoration:rounding_power").and_then(|v| v["float"].as_f64()) {
        obj.insert("roundingPower".into(), v.into());
    }
    if let Some(v) = hypr_option("general:border_size").and_then(|v| v["int"].as_i64()) {
        obj.insert("borderSize".into(), v.into());
    }
    if let Some(v) = hypr_option("animations:enabled").and_then(|v| v["int"].as_i64()) {
        obj.insert("reduceMotion".into(), (v == 0).into());
    }

    // Overrides for screenshots and testing: REX_COMMUNITY_RADIUS=12 etc.
    if let Some(v) = std::env::var("REX_COMMUNITY_RADIUS").ok().and_then(|v| v.parse::<i64>().ok()) {
        obj.insert("radius".into(), v.into());
    }

    derive_surfaces(obj);
    let theme_args = terminal_theme_args(obj);
    obj.insert("terminalTheme".into(), theme_args);
    t
}

fn parse_rgb(hex: &str) -> Option<(f64, f64, f64)> {
    let h = hex.trim_start_matches('#');
    if h.len() < 6 {
        return None;
    }
    let n = u32::from_str_radix(&h[..6], 16).ok()?;
    Some((((n >> 16) & 0xff) as f64, ((n >> 8) & 0xff) as f64, (n & 0xff) as f64))
}

fn mix(a: &str, b: &str, t: f64) -> String {
    match (parse_rgb(a), parse_rgb(b)) {
        (Some(a), Some(b)) => {
            let f = |x: f64, y: f64| (x + (y - x) * t).round().clamp(0.0, 255.0) as u8;
            format!("#{:02x}{:02x}{:02x}", f(a.0, b.0), f(a.1, b.1), f(a.2, b.2))
        }
        _ => a.to_string(),
    }
}

fn luminance(hex: &str) -> f64 {
    parse_rgb(hex).map(|(r, g, b)| (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0).unwrap_or(0.0)
}

/// WCAG contrast between two colors, 1 to 21.
fn contrast(a: &str, b: &str) -> f64 {
    let lin = |c: f64| {
        let c = c / 255.0;
        if c <= 0.03928 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
    };
    let rel = |hex: &str| {
        parse_rgb(hex).map(|(r, g, b)| 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)).unwrap_or(0.0)
    };
    let (x, y) = (rel(a), rel(b));
    (x.max(y) + 0.05) / (x.min(y) + 0.05)
}

/// What to draw on a filled color: white, as Rex does, unless the fill is
/// light enough that the theme's darkest color reads better.
fn on_color(fill: &str, chrome: &str, fg: &str) -> String {
    let dark = if luminance(chrome) < luminance(fg) { chrome } else { fg };
    let white = contrast(fill, "#ffffff");
    if white >= 3.0 || white >= contrast(fill, dark) { "#ffffff".into() } else { dark.into() }
}

/// `fg` mixed toward `bg` by `t`, backed off toward `fg` until it reads at
/// `min` contrast against `on`. Rex's ratios hold on dark themes; light
/// themes need the floor.
fn readable_mix(fg: &str, bg: &str, t: f64, on: &str, min: f64) -> String {
    readable_mix_on(fg, bg, t, &[on], min)
}

/// `readable_mix`, readable on every one of `on` (text that appears both
/// inside cards and on the window chrome, like the sidebar's).
fn readable_mix_on(fg: &str, bg: &str, t: f64, on: &[&str], min: f64) -> String {
    let mut t = t;
    loop {
        let c = mix(fg, bg, t);
        if t <= 0.0 || on.iter().all(|o| contrast(&c, o) >= min) {
            return c;
        }
        t = (t - 0.02).max(0.0);
    }
}

/// A color as Rex takes it, `#rrggbb`: `#rgb` is expanded and an alpha
/// (`#rrggbbaa`) dropped, since Rex refuses both forms. None for anything
/// else, which then counts as missing.
fn normalize_hex(v: &str) -> Option<String> {
    let h = v.trim().strip_prefix('#')?;
    if !h.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    match h.len() {
        3 => Some(format!("#{}", h.chars().flat_map(|c| [c, c]).collect::<String>().to_ascii_lowercase())),
        6 => Some(format!("#{}", h.to_ascii_lowercase())),
        8 => Some(format!("#{}", h[..6].to_ascii_lowercase())),
        _ => None,
    }
}

/// `color` as small text on every one of `on` at 4.5:1: toward the text
/// color, and past it toward black or white when even the text color
/// misses (a low-contrast theme).
fn state_text(fg: &str, color: &str, on: &[&str]) -> String {
    let reads = |c: &str| on.iter().all(|o| contrast(c, o) >= 4.5);
    let c = readable_mix_on(fg, color, 1.0, on, 4.5);
    if reads(&c) {
        return c;
    }
    // Toward black and toward white: the first that reads everywhere, the
    // nearer of the two if both do, else the end whose worst surface is
    // best.
    let worst = |c: &str| on.iter().map(|o| contrast(c, o)).fold(f64::INFINITY, f64::min);
    let first_reading = |end: &str| {
        (1..=20).map(|i| mix(&c, end, i as f64 / 20.0)).find(|m| reads(m)).map(|m| (contrast(&m, &c), m))
    };
    match (first_reading("#000000"), first_reading("#ffffff")) {
        (Some((da, a)), Some((db, b))) => if da <= db { a } else { b },
        (Some((_, a)), None) => a,
        (None, Some((_, b))) => b,
        (None, None) => if worst("#000000") >= worst("#ffffff") { "#000000".into() } else { "#ffffff".into() },
    }
}

/// Where Activity's state text sits: the popover (container), cards, the
/// sidebar (chrome), and each of those under a row's hover tint (the text
/// color at 6%).
fn state_text_surfaces(card: &str, chrome: &str, fg: &str) -> Vec<String> {
    let container = mix(card, fg, 0.075);
    let mut out = vec![container.clone(), card.to_string(), chrome.to_string()];
    for base in [container, card.to_string(), chrome.to_string()] {
        out.push(mix(&base, fg, 0.06));
    }
    out
}

/// Every surface Rex draws, as a mix of the pane color toward the text color.
/// The ratios come from measuring Rex for Mac's dark theme, so a theme with
/// Rex's colors comes out with Rex's surfaces, and any other theme (light
/// ones too) gets the same relationships.
fn derive_surfaces(obj: &mut Map<String, Value>) {
    let card = obj["background"].as_str().unwrap_or("#0e1116").to_string();
    let chrome = obj["darkBackground"].as_str().unwrap_or("#0a0d12").to_string();
    let fg = obj["foreground"].as_str().unwrap_or("#e7edf3").to_string();
    let accent = obj["accent"].as_str().unwrap_or("#3262c0").to_string();
    let state_on = state_text_surfaces(&card, &chrome, &fg);
    let state_on: Vec<&str> = state_on.iter().map(String::as_str).collect();
    let surfaces = [
        ("chrome", chrome.clone()),
        ("card", card.clone()),
        ("cardBorder", mix(&card, &fg, 0.11)),
        ("container", mix(&card, &fg, 0.075)),
        ("containerActive", mix(&card, &fg, 0.14)),
        ("field", mix(&card, &fg, 0.175)),
        ("popoverBorder", mix(&card, &fg, 0.26)),
        ("divider", mix(&card, &fg, 0.24)),
        ("windowBorder", mix(&chrome, &fg, 0.22)),
        ("text", fg.clone()),
        // Secondary and tertiary text also sit on the containers inside
        // cards (Settings groups). The floors are the contrast they have in
        // Rex's dark theme, so light themes read as well as Rex does.
        // The sidebar puts them on the chrome too, so they read there as well.
        ("textSecondary", readable_mix_on(&fg, &card, 0.42, &[&mix(&card, &fg, 0.075), &chrome], 5.0)),
        ("textTertiary", readable_mix_on(&fg, &card, 0.6, &[&mix(&card, &fg, 0.075), &chrome], 2.85)),
        // Placeholders sit on input fields, a shade lighter than containers,
        // so they get their own floor against the field.
        ("textPlaceholder", readable_mix(&fg, &card, 0.6, &mix(&card, &fg, 0.175), 3.0)),
        ("onAccent", on_color(&accent, &chrome, &fg)),
        // The accent and red as small text (Activity's states): toward the
        // text color until they read at 4.5:1 on every surface they sit on.
        ("accentText", state_text(&fg, &accent, &state_on)),
    ];
    for (k, v) in surfaces {
        obj.insert(k.into(), v.into());
    }
    // A theme without its own selection color can resolve one that matches
    // the background, which hides every selection. Use a shade of the text.
    let selection = obj.get("selection").and_then(Value::as_str).unwrap_or("").to_string();
    if parse_rgb(&selection).is_none() || contrast(&selection, &card) < 1.25 {
        // Further toward the text until it stands off the background.
        let mut t = 0.22;
        while t < 1.0 && contrast(&mix(&card, &fg, t), &card) < 1.25 {
            t += 0.02;
        }
        obj.insert("selection".into(), mix(&card, &fg, t.min(1.0)).into());
    }
    // A glyph color for each palette tile, the way onAccent is for accent.
    let on_palette: Vec<Value> = obj["palette"]
        .as_array()
        .map(|p| p.iter().map(|c| Value::from(on_color(c.as_str().unwrap_or("#000000"), &chrome, &fg))).collect())
        .unwrap_or_default();
    obj.insert("onPalette".into(), on_palette.into());
    // Shell commands shown in the app (the setup screen), colored the way a
    // terminal theme would: each at 4.5:1 on the input-field shade they sit
    // on, so yellow on a light theme still reads. Comments are dimmer.
    let field = mix(&card, &fg, 0.175);
    let ansi = |i: usize, fallback: &str| {
        obj["palette"].as_array().and_then(|p| p.get(i)).and_then(Value::as_str).unwrap_or(fallback).to_string()
    };
    for (key, color) in [
        ("codeCommand", ansi(2, "#8fcf7a")),
        ("codeFlag", ansi(3, "#e8c46c")),
        ("codeOperator", ansi(5, "#c08cf0")),
        ("codeString", ansi(6, "#62c7d9")),
    ] {
        let c = state_text(&fg, &color, &[&field]);
        obj.insert(key.into(), c.into());
    }
    obj.insert("codeComment".into(), readable_mix(&fg, &field, 0.45, &field, 3.5).into());
    let red = obj["palette"].as_array().and_then(|p| p.get(1)).and_then(Value::as_str).unwrap_or("#ef6b73").to_string();
    obj.insert(
        "dangerText".into(),
        state_text(&fg, &red, &state_on).into(),
    );
}

/// Standard xterm 256-color entries 16..=255.
fn xterm_extended_color(idx: usize) -> String {
    if (16..=231).contains(&idx) {
        const STEPS: [u8; 6] = [0x00, 0x5f, 0x87, 0xaf, 0xd7, 0xff];
        let n = idx - 16;
        let r = STEPS[n / 36];
        let g = STEPS[(n / 6) % 6];
        let b = STEPS[n % 6];
        format!("#{r:02x}{g:02x}{b:02x}")
    } else {
        let v = (8 + (idx.saturating_sub(232)) * 10).min(255) as u8;
        format!("#{v:02x}{v:02x}{v:02x}")
    }
}

/// Harmonized theme 256-color entries 16..=255 derived from the active theme's
/// background, foreground, and ANSI primaries.
fn theme_extended_color(idx: usize, bg: &str, fg: &str, ansi: &[String]) -> String {
    let base = xterm_extended_color(idx);
    if (232..=255).contains(&idx) {
        let t = (idx - 232) as f64 / 23.0;
        // Stay slightly inside pure bg/fg so grayscale steps remain visible.
        return mix(bg, fg, 0.08 + t * 0.84);
    }
    let Some((br, bg_c, bb)) = parse_rgb(bg) else { return base };
    let Some((fr, fg_c, fb)) = parse_rgb(fg) else { return base };
    let n = idx - 16;
    let r_i = (n / 36) as f64 / 5.0;
    let g_i = ((n / 6) % 6) as f64 / 5.0;
    let b_i = (n % 6) as f64 / 5.0;
    // Anchor the cube's dark corner near the theme background and tint toward
    // the theme's ANSI red/green/blue primaries when present.
    let red = ansi.get(1).and_then(|s| parse_rgb(s)).unwrap_or((220.0, 70.0, 70.0));
    let grn = ansi.get(2).and_then(|s| parse_rgb(s)).unwrap_or((70.0, 200.0, 90.0));
    let blu = ansi.get(4).and_then(|s| parse_rgb(s)).unwrap_or((70.0, 120.0, 230.0));
    let xterm_rgb = parse_rgb(&base).unwrap_or((0.0, 0.0, 0.0));
    let r = (xterm_rgb.0 * 0.72 + (br * (1.0 - r_i) + red.0.max(fr) * r_i) * 0.28).clamp(0.0, 255.0);
    let g = (xterm_rgb.1 * 0.72 + (bg_c * (1.0 - g_i) + grn.1.max(fg_c) * g_i) * 0.28).clamp(0.0, 255.0);
    let b = (xterm_rgb.2 * 0.72 + (bb * (1.0 - b_i) + blu.2.max(fb) * b_i) * 0.28).clamp(0.0, 255.0);
    format!("#{:02x}{:02x}{:02x}", r.round() as u8, g.round() as u8, b.round() as u8)
}

/// The `com.superlogical.terminal.set_theme` arguments for these tokens.
fn terminal_theme_args(obj: &Map<String, Value>) -> Value {
    let ansi: Vec<String> = obj["palette"]
        .as_array()
        .map(|p| p.iter().filter_map(|c| c.as_str().map(str::to_string)).collect())
        .unwrap_or_default();
    let mut palette: Vec<Value> = ansi
        .iter()
        .enumerate()
        .map(|(i, c)| Value::from(format!("{i}={c}")))
        .collect();
    let bg = obj.get("terminalBackground").and_then(Value::as_str).unwrap_or("#0e1116");
    let fg = obj.get("terminalForeground").and_then(Value::as_str).unwrap_or("#e7edf3");
    let extended = obj.get("useExtendedPalette").and_then(Value::as_bool).unwrap_or(true);
    for idx in 16..=255 {
        let hex = if extended {
            theme_extended_color(idx, bg, fg, &ansi)
        } else {
            xterm_extended_color(idx)
        };
        palette.push(Value::from(format!("{idx}={hex}")));
    }
    json!({
        "foreground": obj.get("terminalForeground").unwrap_or(&obj["foreground"]),
        "background": obj.get("terminalBackground").unwrap_or(&obj["background"]),
        "cursor": obj["brightForeground"],
        "palette": palette,
        "scheme": obj["mode"],
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn surfaces(card: &str, chrome: &str, fg: &str, accent: &str, palette: &[&str]) -> Map<String, Value> {
        let mut obj = Map::new();
        obj.insert("background".into(), card.into());
        obj.insert("darkBackground".into(), chrome.into());
        obj.insert("foreground".into(), fg.into());
        obj.insert("accent".into(), accent.into());
        obj.insert("palette".into(), palette.iter().map(|c| Value::from(*c)).collect::<Vec<_>>().into());
        derive_surfaces(&mut obj);
        obj
    }

    #[test]
    fn light_theme_text_reads_on_containers() {
        // Flexoki Light.
        let t = surfaces("#FFFCF0", "#F2F0E5", "#100F0F", "#205EA6", &["#AF3029", "#66800B", "#D0A215"]);
        let container = t["container"].as_str().unwrap();
        assert!(contrast(t["textSecondary"].as_str().unwrap(), container) >= 5.0);
        assert!(contrast(t["textTertiary"].as_str().unwrap(), container) >= 2.85);
        let field = mix("#FFFCF0", "#100F0F", 0.175);
        assert!(contrast(t["textPlaceholder"].as_str().unwrap(), &field) >= 3.0);
        // A light yellow tile gets the dark glyph; deep red keeps white.
        let on = t["onPalette"].as_array().unwrap();
        assert_eq!(on[0], "#ffffff");
        assert_eq!(on[2], "#100F0F");
    }

    #[test]
    fn sidebar_text_reads_on_light_chrome() {
        // Catppuccin Latte's legacy shades: chrome much darker than the card.
        // Even the foreground only reaches 3.89:1 there, so secondary text
        // goes all the way to it (it was 3.19:1); tertiary meets its floor.
        let t = surfaces("#eff1f5", "#b3b5b8", "#4c4f69", "#1e66f5", &["#d20f39", "#40a02b", "#df8e1d"]);
        assert_eq!(t["textSecondary"], "#4c4f69");
        assert!(contrast(t["textTertiary"].as_str().unwrap(), "#b3b5b8") >= 2.85);
    }

    #[test]
    fn normalizes_hex_colors() {
        assert_eq!(normalize_hex("#fff").as_deref(), Some("#ffffff"));
        assert_eq!(normalize_hex("#1A1B26").as_deref(), Some("#1a1b26"));
        assert_eq!(normalize_hex("#1a1b26ff").as_deref(), Some("#1a1b26"));
        for bad in ["", "#", "1a1b26", "#12345", "#gggggg", "red"] {
            assert_eq!(normalize_hex(bad), None, "{bad}");
        }
    }

    #[test]
    fn selection_never_matches_the_background() {
        let selection = |bg: &str, fg: &str, sel: &str| {
            let mut obj = Map::new();
            for (k, v) in [("background", bg), ("darkBackground", bg), ("foreground", fg), ("accent", "#2671d9"),
                           ("selection", sel)] {
                obj.insert(k.into(), v.into());
            }
            obj.insert("palette".into(), Vec::<Value>::new().into());
            derive_surfaces(&mut obj);
            obj["selection"].as_str().unwrap().to_string()
        };
        let sel = selection("#ffffff", "#111111", "#ffffff");
        assert!(contrast(&sel, "#ffffff") >= 1.25, "{sel}");
        assert!(contrast(&sel, "#111111") >= 4.5, "{sel}");
        // A dim foreground mixes further, to clear the same floor.
        let sel = selection("#000000", "#757575", "#000000");
        assert!(contrast(&sel, "#000000") >= 1.25, "{sel}");
        // A real selection color stays.
        assert_eq!(selection("#0e1116", "#e7edf3", "#2b3a55"), "#2b3a55");
    }

    #[test]
    fn state_text_reads() {
        let t = surfaces("#0e1116", "#0a0d12", "#e7edf3", "#3262c0", &["#1b1e23", "#ef6b73"]);
        for k in ["accentText", "dangerText"] {
            let c = t[k].as_str().unwrap();
            for on in state_text_surfaces("#0e1116", "#0a0d12", "#e7edf3") {
                let on = on.as_str();
                assert!(contrast(c, on) >= 4.5, "{k} {c} on {on}");
            }
        }
    }

    #[test]
    fn state_text_reads_on_low_contrast_light_theme() {
        let t = surfaces("#f0f0f0", "#f0f0f0", "#666666", "#3262c0", &["#1b1e23", "#ef6b73"]);
        for k in ["accentText", "dangerText"] {
            let c = t[k].as_str().unwrap();
            for on in state_text_surfaces("#f0f0f0", "#f0f0f0", "#666666") {
                assert!(contrast(c, &on) >= 4.5, "{k} {c} on {on}");
            }
        }
    }

    #[test]
    fn state_text_picks_the_end_that_reads() {
        // Mid-grey cards and chrome with darker text: white misses on the
        // chrome, black clears everywhere.
        let t = surfaces("#7f7f7f", "#7b7b7b", "#626262", "#3262c0", &["#1b1e23", "#ef6b73"]);
        let c = t["dangerText"].as_str().unwrap();
        for on in state_text_surfaces("#7f7f7f", "#7b7b7b", "#626262") {
            assert!(contrast(c, &on) >= 4.5, "{c} on {on}");
        }
    }

    #[test]
    fn light_defaults_read_on_light_backgrounds() {
        for c in ["#c4313b", "#2f7d32", "#8a6100", "#2f5fbf", "#8e44ad", "#0f6e7d"] {
            assert!(contrast(c, "#f6f1e9") >= 4.5, "{c}");
        }
    }

    #[test]
    fn dark_theme_keeps_rex_ratios() {
        let t = surfaces("#0e1116", "#0a0d12", "#e7edf3", "#3262c0", &[]);
        assert_eq!(t["textSecondary"], mix("#e7edf3", "#0e1116", 0.42));
        assert_eq!(t["textTertiary"], mix("#e7edf3", "#0e1116", 0.6));
        assert_eq!(t["onAccent"], "#ffffff");
    }

    #[test]
    fn reads_family_from_pango_font_descriptions() {
        assert_eq!(pango_font_family("'SF Pro Text 11'\n").as_deref(), Some("SF Pro Text"));
        assert_eq!(pango_font_family("'Ubuntu Sans Bold Italic 11'").as_deref(), Some("Ubuntu Sans"));
        assert_eq!(pango_font_family("'Cantarell, Sans Semi-Bold 10.5'").as_deref(), Some("Cantarell"));
        assert_eq!(pango_font_family("'Inter 14px'").as_deref(), Some("Inter"));
        assert_eq!(pango_font_family("Adwaita Sans").as_deref(), Some("Adwaita Sans"));
        // A family that is only a style word stays put.
        assert_eq!(pango_font_family("'Black 12'").as_deref(), Some("Black"));
        assert_eq!(pango_font_family("''"), None);
        assert_eq!(pango_font_family("'12'"), None);
    }

    #[test]
    fn reads_ghostty_font_size_from_config_dir() {
        let dir = std::env::temp_dir().join(format!("la-ghostty-font-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("ghostty")).unwrap();
        assert_eq!(ghostty_font_size_px(&dir), None);
        std::fs::write(
            dir.join("ghostty/config"),
            "# font-size = 99\nfont-size = 12\nfont-size = -5\nfont-size = 30\n",
        )
        .unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(40));
        // Empty `font-size =` resets to unset/default.
        std::fs::write(dir.join("ghostty/config"), "font-size = 21\nfont-size =\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), None);
        // Includes run after the declaring files; optional `?` and quotes work.
        std::fs::write(dir.join("ghostty/inc.conf"), "font-size = 29\n").unwrap();
        std::fs::write(dir.join("ghostty/config"), "config-file = \"?inc.conf\"\nfont-size = 15\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(39));
        // `config.ghostty` runs before queued `config-file` includes from `config`.
        std::fs::write(dir.join("ghostty/config.ghostty"), "font-size = 18\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(39));
        // Empty `config-file =` clears earlier queued includes.
        std::fs::write(dir.join("ghostty/config.ghostty"), "config-file =\nfont-size = 15\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(20));
        // Self-including cycles terminate cleanly.
        std::fs::write(dir.join("ghostty/config"), "font-size = 18\nconfig-file = config\n").unwrap();
        std::fs::remove_file(dir.join("ghostty/config.ghostty")).unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(24));
        // Nested includes follow a single indexed BFS queue (a -> c runs after b).
        std::fs::write(dir.join("ghostty/c"), "font-size = 30\n").unwrap();
        std::fs::write(dir.join("ghostty/b"), "font-size = 20\n").unwrap();
        std::fs::write(dir.join("ghostty/a"), "font-size = 15\nconfig-file = c\n").unwrap();
        std::fs::write(dir.join("ghostty/config"), "config-file = a\nconfig-file = b\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(40));
        // Empty `config-file =` inside `a` clears pending sibling `b`.
        std::fs::write(dir.join("ghostty/a"), "font-size = 15\nconfig-file =\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(20));
        // Duplicate includes are skipped once loaded (a, b, a -> b's 20 pt wins).
        std::fs::write(dir.join("ghostty/a"), "font-size = 15\n").unwrap();
        std::fs::write(dir.join("ghostty/config"), "config-file = a\nconfig-file = b\nconfig-file = a\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(27));
        // Optional `?` before outer quotes (`?"file with spaces"`).
        std::fs::write(dir.join("ghostty/file with spaces"), "font-size = 25\n").unwrap();
        std::fs::write(dir.join("ghostty/config"), "config-file = ?\"file with spaces\"\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(33));
        // Relative symlink include resolves nested relative includes from its target dir.
        std::fs::create_dir_all(dir.join("ghostty/configs")).unwrap();
        std::fs::write(dir.join("ghostty/configs/font"), "font-size = 30\n").unwrap();
        std::fs::write(dir.join("ghostty/configs/actual"), "font-size = 15\nconfig-file = font\n").unwrap();
        std::os::unix::fs::symlink("configs/actual", dir.join("ghostty/linked")).unwrap();
        std::fs::write(dir.join("ghostty/config"), "config-file = linked\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(40));
        // Absolute symlink alias keeps its path spelling for dedup, so a, b, abs(alias_a) ends at a's 15 pt.
        std::os::unix::fs::symlink(dir.join("ghostty/a"), dir.join("ghostty/alias_a")).unwrap();
        let abs_alias = dir.join("ghostty/alias_a");
        std::fs::write(
            dir.join("ghostty/config"),
            format!("config-file = a\nconfig-file = b\nconfig-file = {}\n", abs_alias.display()),
        )
        .unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(20));
        // Leading UTF-8 BOM doesn't hide the first directive.
        std::fs::write(dir.join("ghostty/config"), "\u{feff}font-size = 30\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(40));
        // Absolute path with `/./` keeps its own dedup key (a 15pt, b 21pt, /..././a 15pt -> 15pt).
        std::fs::write(dir.join("ghostty/b"), "font-size = 21\n").unwrap();
        std::fs::write(
            dir.join("ghostty/config"),
            format!(
                "config-file = {0}/a\nconfig-file = {0}/b\nconfig-file = {0}/./a\n",
                dir.join("ghostty").display()
            ),
        )
        .unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(20));
        // Explicitly including the top-level `config` after `b` re-applies `config` once.
        std::fs::write(
            dir.join("ghostty/config"),
            "font-size = 15\nconfig-file = b\nconfig-file = config\n",
        )
        .unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(20));
        // Quoted filenames preserve leading/trailing whitespace and literal backslashes.
        std::fs::write(dir.join("ghostty/ file "), "font-size = 24\n").unwrap();
        std::fs::write(dir.join("ghostty/file"), "font-size = 16\n").unwrap();
        std::fs::write(dir.join("ghostty/config"), "config-file = \" file \"\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(32));
        std::fs::write(dir.join("ghostty/config"), "config-file = ?\" file \"\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(32));
        std::fs::write(dir.join("ghostty/config"), "config-file = \"? file \"\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(32));
        std::fs::write(dir.join("ghostty/a\\b"), "font-size = 24\n").unwrap();
        std::fs::write(dir.join("ghostty/ab"), "font-size = 42\n").unwrap();
        std::fs::write(dir.join("ghostty/config"), "config-file = \"a\\b\"\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(32));
        // Empty quoted `config-file = ""` clears earlier includes; `font-size = ""` resets to default;
        // `config-file = ?""` and `"?"` do not clear earlier includes.
        std::fs::write(dir.join("ghostty/base"), "font-size = 30\n").unwrap();
        std::fs::write(
            dir.join("ghostty/config"),
            "font-size = 16\nconfig-file = base\nconfig-file = \"\"\n",
        )
        .unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(21));
        std::fs::write(
            dir.join("ghostty/config"),
            "font-size = 16\nconfig-file = base\nconfig-file = ?\"\"\n",
        )
        .unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(40));
        std::fs::write(dir.join("ghostty/config"), "font-size = 30\nfont-size = \"\"\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), None);
        // Hexadecimal and underscore-separated Ghostty font sizes (Zig parseFloat).
        std::fs::write(dir.join("ghostty/config"), "font-size = 22\nfont-size = 0x10\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(21));
        std::fs::write(dir.join("ghostty/config"), "font-size = 0x10.8p0\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(22));
        std::fs::write(dir.join("ghostty/config"), "font-size = 0x10p1\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(43));
        std::fs::write(dir.join("ghostty/config"), "font-size = 1_6\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(21));
        // Huge hex mantissa offset by negative exponent does not overflow before scaling.
        let huge_hex = format!("font-size = 13\nfont-size = 0x1{}p-1020\n", "0".repeat(256));
        std::fs::write(dir.join("ghostty/config"), huge_hex).unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(21));
        let tiny_frac = format!("font-size = 0x0.{}1p1032\n", "0".repeat(256));
        std::fs::write(dir.join("ghostty/config"), tiny_frac).unwrap();
        assert_eq!(ghostty_font_size_px(&dir), Some(21));
        std::fs::write(dir.join("ghostty/config"), "font-size = \" 20 \"\n").unwrap();
        assert_eq!(ghostty_font_size_px(&dir), None);
        // Double signs are invalid and keep the previous valid font size.
        for bad in ["--16", "++16", "+-16", "-+16", "--0x10", "++0x10"] {
            std::fs::write(dir.join("ghostty/config"), format!("font-size = 30\nfont-size = {bad}\n")).unwrap();
            assert_eq!(ghostty_font_size_px(&dir), Some(40), "bad font-size {bad:?} should be ignored");
        }
        // `~//...` preserves `$HOME` instead of letting PathBuf::join treat `/...` as absolute,
        // and missing/empty `HOME` returns None without panicking.
        let fake_home = std::ffi::OsStr::new("/tmp/rex-community-home");
        assert_eq!(
            resolve_ghostty_include_with_home(&dir, "~//configs/a", Some(fake_home)),
            Some(PathBuf::from("/tmp/rex-community-home//configs/a"))
        );
        assert_eq!(resolve_ghostty_include_with_home(&dir, "~//configs/a", None), None);
        assert_eq!(resolve_ghostty_include_with_home(&dir, "~/configs/a", Some(std::ffi::OsStr::new(""))), None);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn loads_builtin_themes_and_imports_ghostty_and_iterm() {
        let builtins = builtin_themes();
        assert_eq!(builtins.len(), 41);
        assert!(builtins.iter().any(|t| t.id == "merino-dark" && t.appearance == "dark"));
        assert!(builtins.iter().any(|t| t.id == "merino-light" && t.appearance == "light"));

        let ghostty = "\
            background = #111820\n\
            foreground = #d8e2ec\n\
            cursor-color = #4fe3c1\n\
            selection-background = #223344\n\
            palette = 1=#ff5555\n\
            palette = 4=#4a90e2\n";
        let gt = parse_ghostty_theme_file(ghostty, "My Ghostty").unwrap();
        assert_eq!(gt.appearance, "dark");
        assert_eq!(gt.background, "#111820");
        assert_eq!(gt.ansi[1], "#ff5555");
        assert_eq!(gt.ansi[4], "#4a90e2");

        let iterm = r#"<?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
          <key>Background Color</key><dict>
            <key>Red Component</key><real>0.98</real>
            <key>Green Component</key><real>0.96</real>
            <key>Blue Component</key><real>0.92</real>
          </dict>
          <key>Foreground Color</key><dict>
            <key>Red Component</key><real>0.1</real>
            <key>Green Component</key><real>0.1</real>
            <key>Blue Component</key><real>0.1</real>
          </dict>
          <key>Ansi 1 Color</key><dict>
            <key>Red Component</key><real>0.8</real>
            <key>Green Component</key><real>0.2</real>
            <key>Blue Component</key><real>0.2</real>
          </dict>
        </dict></plist>"#;
        let it = parse_itermcolors_file(iterm, "Warm Paper").unwrap();
        assert_eq!(it.appearance, "light");
        assert_eq!(it.background, "#faf5eb");
        assert_eq!(it.ansi[1], "#cc3333");
        assert_eq!(decode_theme_path("file:///tmp/my%20theme%20(1).itermcolors"), PathBuf::from("/tmp/my theme (1).itermcolors"));
        assert_eq!(decode_theme_path("file://localhost/tmp/caf%C3%A9.conf"), PathBuf::from("/tmp/café.conf"));
        assert_eq!(xterm_extended_color(16), "#000000");
        assert_eq!(xterm_extended_color(231), "#ffffff");
        assert_eq!(xterm_extended_color(232), "#080808");
        assert_ne!(
            theme_extended_color(232, "#faf5eb", "#1f2328", &it.ansi),
            xterm_extended_color(232)
        );
    }
}
