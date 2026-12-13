# Design: looking like Rex on Linux

Rex Community Client should look and feel like Rex, not like a GTK or KDE app, while respecting the desktop's light or dark preference, fonts, and, under Hyprland, its corner radius and motion. This doc is the visual spec we build against.

It's based on three videos of Rex for Mac 0.1.0-preview builds:

- [Rex Demo: Remote Copy/Paste, Drag/Drop, and Port Forwarding](https://www.youtube.com/watch?v=pkH_WJApzH0) (Mitchell Hashimoto, horizontal tabs)
- [Rex vs Herdr: Which One Should You Actually Use?](https://www.youtube.com/watch?v=TJg1J9X_-Ps) (Drucial, vertical sidebar, split panes)
- [Why I'm betting on Rex](https://www.youtube.com/watch?v=zZYWQRE-0xs) (reemus_dev, vertical sidebar with many sessions)

Frames and crops live in `~/Work/rex-community-research/videos/`, outside the repo. We rebuild the look; we don't ship Rex's icons, SF Symbols, mascot or any other asset.

## The overall feel

- Dark, quiet chrome. The chrome is a shade darker than the terminal, and the terminal is the brightest surface in the window.
- Panes are rounded cards inset from the window edge, not edge-to-edge grids with 1px dividers.
- One accent color does all the signalling: the focused pane border, the selected palette row, activity dots.
- Very little text in the chrome. Icons are thin line glyphs, and labels are the system UI font at small sizes.
- Monospace only inside terminals.

## Window chrome

There are two layouts, switchable with `client.tab_style.toggle`.

### Horizontal (toolbar with tabs)

One row, about 36px tall:

1. Window controls (macOS traffic lights; on Linux we skip them, since Hyprland owns window management).
2. A session chip: a small host glyph, the session label in semibold ("Rex Docs"), and the host label under it in a smaller, dimmer weight ("Studio").
3. Tabs as pills: rounded capsule, faint fill, hairline border. Each one has a program icon (a stack when there are several programs) and a title that fades out instead of using an ellipsis ("fish ~/Developer/superlogical/").
4. Right side: an eye (Activity), a ⌘ glyph (command palette), and + (new tab).

### Vertical (sidebar)

- The toolbar icons move to the top of the sidebar: sidebar toggle, eye, ⌘, +. The eye gets a small accent dot when there's unseen activity.
- Sessions are grouped by host. Each host header has a laptop glyph and the host name ("This Mac", "Omakase Work").
- Under each host there's a dim, smaller session label ("rex-vs-herdr", "solar-vale"), then one row per tab.
- A tab row has a program icon (a terminal glyph in a dark rounded square, or the program's own icon, such as Claude's orange one), then the title. The selected row is a pill with a lighter fill.
- Rows show an accent dot on the icon for unseen activity, and a "..." menu on hover.

## Panes

- Each pane is a rounded card with a few pixels of inset from its neighbours and from the window edge.
- **Pane header:** program glyph and title on the left ("zsh ~/Dev/drucial-dots"). On the right are line icons for split right, split down, float, zoom and close. Settings control whether the header is always shown, shown on hover, or hidden.
- **Focused pane:** no outline by default. The focused pane has the solid cursor and the others a hollow one. An accent border is a setting ("Highlight Focused Pane").
- **Inactive panes:** their surface fades into the window by default, so only the focused pane is a lighter card. Measured on Rex for Mac: an unfocused pane is `#0a0d12` like the chrome, with a barely visible edge and a dimmer header title. Fading the content too is a setting.
- **Floating panes:** a card above the layout with a soft shadow drawn behind the card, never over the terminal. Drag the header to move one, any edge to resize it. Minimized ones wait as capsules in a corner of the tab (Settings > Interface > Floating Windows).
- **Moving panes:** drag a pane's header onto another pane. Near an edge it splits there; in the middle the two swap. Dropping it on a tab in the sidebar or tab strip moves it into that tab.
- **Zoomed pane:** a small floating control in the pane's top-right with an un-zoom button and close.

## Command palette

This is the hub, so it has to feel great.

- A floating card near the top centre, about 560px wide, with a large radius and a dark translucent fill over the window.
- A search field with a magnifier, the query in large text, and a round clear button.
- Results grouped under dim section headers ("Commands", "Pane").
- The selected row is a full-width pill in the accent color. The matching part of the title is bold.
- Rows that open a sub-page ("Forward Port...") end in a chevron.
- Shortcuts are right-aligned in a dim glyph style.
- A footer with keycap hints, such as "Change Keybinding ⌘↩" and "Action ↩".
- Pages reuse the same shell: themes, hosts, key modes, port forwards, Lua prompts (`rex.ui.input` / `rex.ui.pick`), SSH answers.

## Motion

- Short and decisive: Rex has Snappy, Natural and Off modes. Palette and popovers fade and scale in from about 96%.
- New panes slide in from the side they split from, and closing collapses the space.
- Cursor trails and other effects are shaders. The Mac app runs Ghostty-style GLSL cursor shaders, which is a big reason this needs a GPU UI stack.

## Measurements

Taken from full-resolution screenshots of Rex for Mac 0.1.0-preview.34 with its default dark theme (2026-11-25). Sizes are in points.

| Element | Measurement |
| --- | --- |
| Window background, sidebar, toolbar | `#0a0d12` |
| Pane card | `#0e1116`, 1pt edge `#26292d`, inset 8pt from the window, 8–9pt between cards |
| Sidebar | 239pt wide; session header 12pt semibold `#797d83`; rows 30pt capsules on a 32pt pitch, 9pt from the sidebar edge |
| Selected row and active tab | `#2d3035` with a 1pt lighter rim (`#4b4d4f` top, `#43464b` bottom) |
| Tab strip | one 32pt capsule `#1e2023`, tabs up to about 238pt wide, 1pt `#47484b` dividers between inactive tabs |
| Pane header | about 36pt tall, program icon and 13pt title, five icons on a 24pt pitch |
| Palette, menus, session popover | `#1e2023`, 1pt `#4b4d4f` edge, palette 328pt wide and 80pt below the window top; search field `#353739` |
| Selection and accent | `#3262c0` with white text |

Rex Community Client reproduces these as mixes of the pane color toward the text color (see `derive_surfaces` in `app/src/theme.rs`), so any theme gets the same relationships.

## Theme tokens

Native installs on Omarchy follow its current colors by default in Auto mode. The client watches `~/.local/state/omarchy/current` for theme switches and uses `omarchy-theme-color` when available to resolve `colors.toml`. It also reads the shell's active border from `shell.toml` and uses Omarchy's monospace font.

When color sync is off, the Auto scheme picks the light or dark Rex theme based on Omarchy's current mode or Qt's desktop preference. An explicit Light or Dark selection overrides Auto. Imported Ghostty and iTerm themes join the same galleries. The snap uses Rex themes and Qt's desktop preference; it does not read Omarchy's state.

| Rex element | Source |
| --- | --- |
| Window / chrome background | The theme's background, mixed toward its text (light) or black (dark) |
| Pane card background | The theme's background |
| Text | The theme's foreground |
| Accent (focused pane, palette selection, dots) | The theme's blue (ANSI 4) |
| Terminal palette | The theme's 16 ANSI colors |
| UI font | GNOME's interface font, when running on GNOME |
| Terminal font size | Ghostty's `font-size`, when it's set |
| Corner radius (cards, palette, pills) | Rex's own by default; "Corner Style: Match Hyprland" uses `decoration:rounding` |
| Reduce motion | Hyprland animations off |

The Hyprland values refresh on every Hyprland config reload.

## Icons

- Line icons at about 1.5px stroke: [Lucide](https://lucide.dev) (ISC license).
- Program glyphs are Rex for Mac's own 173 glyphs, imported by `scripts/import-rex-glyphs.py` (see `app/resources/glyphs/README.md`). Tabs show them on small beveled tiles; Claude Code and Codex get their brand tiles, shells get the terminal glyph in the theme's green. Pane headers show the bare glyph.
- A tab running several programs stacks their tiles, focused pane in front and the others peeking out above it.
- Glyphs are picked by process name, with Rex's aliases (nvim is neovim, cargo is rust) and Claude Code spotted by its title.
