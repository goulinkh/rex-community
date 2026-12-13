# Rex Community Client

<img alt="Rex Community Client" src="packaging/icons/rex-community.png" width="96">

Unofficial Linux client for [Rex](https://www.superlogical.com/rex/docs/), until Superlogical ships an official one. Built with Qt 6 Quick, Rust, and `libghostty-vt` for Wayland.

> **Disclaimer:** Rex Community Client is an unofficial, independent project and is not affiliated with, endorsed by, or maintained by Superlogical or the official Rex project. It is **only a client** for Rex — it does not include or bundle the Rex server.

## Features

- Native Wayland client for local and remote (`ssh://`, `http://`, `https://`, Tailscale) Rex servers
- Terminal rendering backed by statically linked `libghostty-vt` (Kitty graphics, ligatures, cursor styles, OSC 52 clipboard, clickable links with automatic SSH port forwarding)
- Tiled splits, multi-pane floating windows, pane zoom, drag-and-drop tabs/panes, and session/tab activity tracking
- Live Omarchy theme sync on native installs, plus built-in Rex themes and Ghostty/iTerm theme import
- Command Palette, interactive Settings window, and customizable keyboard shortcuts

## Installing

Rex Community Client is a client only and needs a Rex server, either on this machine or on a remote host.

### Rex server

If `rex version` doesn't work yet, install Rex with Superlogical's script, from their [Linux installation guide](https://www.superlogical.com/rex/docs/linux/installation). On Ubuntu and Debian it adds their apt repository, so Rex updates with the rest of the system; it also handles Fedora, openSUSE, Arch and Alpine.

```sh
curl -fsSL https://pkgs.superlogical.com/rex/install.sh | sh -s -- --dry-run   # optional: see what it will do
curl -fsSL https://pkgs.superlogical.com/rex/install.sh | sh
rex server install    # keep your personal server running, even when logged out; no sudo
rex version
```

Don't run `sudo apt install rex` before that: Ubuntu's own archive has an unrelated package called `rex`, a Perl deployment tool. The script pins Superlogical's package above it; `apt-cache policy rex` should show `pkgs.superlogical.com`.

When the client can't find a server, it shows these same commands with a Copy button.

### Omarchy and Arch Linux (native, no Snap)

Download the native pacman package from [GitHub Releases](https://github.com/goulinkh/rex-community/releases/latest). Pick `aarch64` for 64-bit ARM or `x86_64` for Intel/AMD (`uname -m` shows which one you need). Update your system first, then install the downloaded file. For example, on ARM64:

```sh
sudo pacman -Syu
sudo pacman -U ./rex-community-0.1.3-1-aarch64.pkg.tar.zst
```

Launch **Rex Community Client** from your app launcher, or run `rex-community`. The native client connects directly to the Rex server; it doesn't need `snapd` or the snap bridge.

On Omarchy, **Settings → Themes → Follow Omarchy theme** is on by default. Switching themes in Omarchy updates both the client and its terminals without a restart. Choose a Rex theme to turn off color sync, or lock Light or Dark under **Settings → Interface** to pause it. Omarchy's monospace font and Hyprland's window settings are still available.

To build the package yourself instead, use the included [PKGBUILD](packaging/arch/PKGBUILD) on a matching Arch or Arch Linux ARM system with `base-devel` installed:

```sh
cd packaging/arch
makepkg -si
```

### Snap

Once published to the Snap Store, install Rex Community Client on Ubuntu or any Linux distribution with `snapd`:

```sh
sudo snap install rex-community
```

The snap is sandboxed and can't reach your local Rex server on its own. Install the [Rex server](#rex-server) first if you haven't, then run this once in a normal terminal so the snap can reach it:

```sh
sh /snap/rex-community/current/bin/rex-host-bridge
```

It adds a systemd user socket that forwards the snap's connections to the server. Remote servers work without it. A few features that need the host's `rex` command or your dotfiles aren't available in the snap: starting and stopping the server, port forwarding, agent integrations, Omarchy theme sync, and reading desktop settings such as Hyprland's corners.

To build the `.snap` package locally from this repository:

```sh
snapcraft pack
sudo snap install ./rex-community_*.snap --dangerous
```

See [docs/snap.md](docs/snap.md) for what works in the snap, how the bridge works, and the release checklist.

### Build from source

Rex Community Client targets Wayland and builds on any modern Linux distribution with Qt 6.9+ and Rust 1.90+.

Dependencies:

- Rust 1.90+ (`cargo`) and the LLVM linker (`lld`)
- Qt 6.9+ development packages: Base, Declarative (Qt Quick), Wayland, SVG, and ShaderTools
  - **Arch:** `qt6-base qt6-declarative qt6-wayland qt6-svg qt6-shadertools pkgconf`
  - **Fedora:** `qt6-qtbase-devel qt6-qtdeclarative-devel qt6-qtwayland-devel qt6-qtsvg-devel qt6-qtshadertools-devel pkgconf-pkg-config`
  - **Debian / Ubuntu:** `qt6-base-dev qt6-declarative-dev qt6-wayland-dev libqt6svg6-dev libqt6shadertools6-dev pkg-config`
- System libraries: `fontconfig`, `libxkbcommon`, `wayland` (plus their `-dev`/`-devel` headers on Fedora/Debian/Ubuntu)
- Zig 0.17+ (only required to build `libghostty-vt`)

Clone the repo, build `libghostty-vt` once (downloaded from Ghostty's release archive and checked against pinned SHA-256 hashes), then build the app:

```sh
git clone https://github.com/goulinkh/rex-community.git
cd rex-community
scripts/build-libghostty-vt.sh
cargo build --release -p rex-community
```

Run it directly from `./target/release/rex-community`, or install the binary, desktop entry, and icon for your user:

```sh
install -Dm755 target/release/rex-community ~/.local/bin/rex-community
install -Dm644 packaging/rex-community.desktop ~/.local/share/applications/rex-community.desktop
install -Dm644 packaging/icons/rex-community.png ~/.local/share/icons/hicolor/512x512/apps/rex-community.png
```

To link against a prebuilt `libghostty-vt`, set `LIBGHOSTTY_VT_DIR` to a prefix containing `include/ghostty/vt.h` and `lib/libghostty-vt.a`.

## Running

Rex Community Client connects to your local Rex server by default. You can also pass a server endpoint or launch a command directly:

```sh
rex-community                                # Connect to the default local Rex server
rex-community -S /path/to/rex.sock           # Connect to a specific Rex socket or endpoint
rex-community -e nvim                        # Open a command in a new pane
```

Settings and custom themes live under `~/.config/rex-community/`.

## Keyboard Shortcuts

Defaults follow Rex for Mac using `Ctrl+Shift` and `Ctrl+Alt` so `Super` stays free for your window manager and terminal control keys (`Ctrl+C`, `Ctrl+D`, `Ctrl+R`, `Alt+Left/Right`, etc.) pass through to shells and editors.

You can rebind or clear any shortcut in **Settings > Shortcuts** (`Ctrl+,`).

### App & Window

| Shortcut | Action |
| --- | --- |
| `Ctrl+Shift+P` | Command Palette |
| `Ctrl+,` | Settings |
| `F11` | Toggle Full Screen |
| `Ctrl+Space` | Leader key (press twice to send it to the terminal) |

### Sessions

| Shortcut | Action |
| --- | --- |
| `Ctrl+Shift+N` | New Session |
| `Ctrl+Shift+K` | Change Session |
| `Alt+Shift+1` - `Alt+Shift+9` | Switch to Session 1 - 9 |
| `Alt+Shift+]` | Next Session |
| `Alt+Shift+[` | Previous Session |
| `Ctrl+Shift+R` | Refresh Sessions |

### Tabs

| Shortcut | Action |
| --- | --- |
| `Ctrl+Shift+T` | New Tab |
| `Ctrl+Alt+W` | Close Tab |
| `Ctrl+Tab`, `Ctrl+Shift+]`, `Ctrl+PgDown` | Show Next Tab |
| `Ctrl+Shift+Tab`, `Ctrl+Shift+[`, `Ctrl+PgUp` | Show Previous Tab |
| `Alt+1` - `Alt+8` | Go to Tab 1 - 8 |
| `Alt+9` | Go to Last Tab |
| `Ctrl+Shift+PgUp` | Move Tab Backward |
| `Ctrl+Shift+PgDown` | Move Tab Forward |

### Panes & Splits

| Shortcut | Action |
| --- | --- |
| `Ctrl+Shift+D`, `Ctrl+Shift+Right`, `Ctrl+Shift+O`, `Alt+Shift+Enter` | Split Right |
| `Ctrl+Shift+E`, `Ctrl+Shift+Down`, `Alt+Enter` | Split Down |
| `Ctrl+Shift+Left` | Split Left |
| `Ctrl+Shift+Up` | Split Up |
| `Ctrl+Alt+D` | Split Pane Best Fit |
| `Ctrl+Shift+Enter` | Zoom / Unzoom Pane |
| `Ctrl+Alt+=` | Balance Splits |
| `Ctrl+Shift+W` | Close Pane |
| `Ctrl+Shift+Z` | Undo Close |
| `Ctrl+Alt+Left/Right/Up/Down` | Focus Pane Left / Right / Up / Down |
| `Alt+]` / `Alt+[` | Focus Next / Previous Pane |
| `Ctrl+Alt+Shift+Left/Right/Up/Down` | Move / Swap Pane Left / Right / Up / Down |
| `Ctrl+Alt+[` / `Ctrl+Alt+]` | Navigate Back / Forward (pane focus history) |

### Floating Windows

| Shortcut | Action |
| --- | --- |
| `Ctrl+Alt+Enter` | Float / Dock Pane |
| `Ctrl+Alt+N` | New Floating Pane |
| `Ctrl+Alt+M` | Minimize / Restore Floating Window |
| `Ctrl+Alt+Shift+Enter` | Minimize / Restore All Floating Windows |

### View & Sidebar

| Shortcut | Action |
| --- | --- |
| `Ctrl+Shift+/` (`Ctrl+?`) | Toggle Sidebar |
| `Ctrl+Shift+S` | Switch Tab Layout (sidebar / top bar) |
| `Ctrl+.` | Toggle Activity View |
| `Ctrl+Alt+F` | Focus Tab Filter |
| `Ctrl+Alt+T` | Reveal Toolbar (when hidden or hover-only) |
| `Ctrl+=` (`Ctrl++`) | Increase Font Size |
| `Ctrl+-` | Decrease Font Size |
| `Ctrl+0` | Reset Font Size |

### Terminal & Clipboard

| Shortcut | Action |
| --- | --- |
| `Ctrl+Shift+C` | Copy Selection |
| `Ctrl+Shift+V` | Paste Clipboard |
| `Shift+Insert` | Paste Primary Selection |
| `Shift+PgUp` / `Shift+PgDown` | Scroll Page Up / Down (primary screen) |

### Leader Sequences (`Ctrl+Space`, then key)

The leader key and the keys after it can be changed under **Leader** in **Settings > Shortcuts**: `Ctrl+S` as the leader for a tmux prefix, say, or `h` / `j` / `k` / `l` to focus panes.

| Key | Action |
| --- | --- |
| `v` | Split Right |
| `h` | Split Down |
| `x` | Close Pane |
| `z` | Zoom / Unzoom Pane |
| `f` | Float / Dock Pane |
| `=` | Balance Splits |
| `c` | New Tab |
| `k` | Close Tab |
| `r` | Rename Tab |
| `1` - `9` | Go to Tab 1 - 9 |
| `s` | Change Session |
| `C` | New Session |
| `R` | Rename Session |
| `K` | Close Session |
| `P` / `N` | Previous / Next Session |
| `?` | Command Palette |
| `Ctrl+Space` | Send literal `Ctrl+Space` to terminal |

## Credits

Based on [Little Arms](https://github.com/ryanrhughes/little-arms) by Ryan Hughes (MIT).

## License

MIT. See [LICENSE](LICENSE). Bundled third-party notices for `libghostty-vt` and Lucide icons are in `LICENSES/`.
