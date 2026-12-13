# Snap packaging (`rex-community`)

How the snap is built, what strict confinement costs, and how to release it.

> **Disclaimer:** Rex Community Client is an unofficial, independent project
> and is not affiliated with, endorsed by, or maintained by Superlogical or the
> official Rex project. It is only a client for Rex; no Rex server is bundled.

## Confinement: strict, no store review

The snap is strictly confined and asks only for interfaces the store grants
without a manual review: `wayland`, `x11`, `desktop`, `desktop-legacy`,
`home`, `network`, `audio-playback` and the `gpu-2604` content interface (from
the `gpu` extension). It also declares `ssh-keys`, which the store allows but
never connects on its own (see below). There's no `classic`, `personal-files`
or `system-files` request, so an upload goes through automated review only.

### Reaching the local Rex server

A strict snap can't open `$XDG_RUNTIME_DIR/rex/server.sock` or run the `rex`
command, so it can't connect to or start the local server by itself. Inside the
snap, `$XDG_RUNTIME_DIR` is `/run/user/$UID/snap.rex-community`, which the snap
is allowed to use, and the client looks for the server at `rex/server.sock`
under it.

`snap/local/rex-host-bridge`, installed as
`/snap/rex-community/current/bin/rex-host-bridge`, puts a socket there. The user
runs it once on the host, after installing Rex the way the README's "Rex
server" section shows (Superlogical's install script, then
`rex server install`):

```sh
sh /snap/rex-community/current/bin/rex-host-bridge           # set up
sh /snap/rex-community/current/bin/rex-host-bridge --remove  # undo
```

It installs systemd user units, chiefly `rex-community-bridge.socket`
and `.service`. The socket listens at
`%t/snap.rex-community/rex/server.sock`, and `systemd-socket-proxyd` forwards
each connection to `%t/rex/server.sock`. The proxy runs as the user, so the
server's peer-credential check accepts it. A socket-activated server
(`rex.socket`) starts when the first connection comes in.

snapd deletes `/run/user/$UID/snap.rex-community` when the snap is removed
(only on a full removal; refreshes keep it), and systemd isn't told, so the
socket unit stays "listening" on a file that's gone. Reinstalling the snap
then showed the setup screen again, and re-running the script did nothing,
because `enable --now` skips a unit that's already active. Two more units
handle this: `rex-community-bridge-heal.path` watches the directory, and
`rex-community-bridge-heal.service` restarts the socket when its file is
missing. The script also restarts the socket itself every time it runs.

The script finishes by connecting through the bridge with
`rex -S unix://… server status`. If Rex isn't installed or no server is
running, it says so and prints the install commands, instead of reporting
success. The bridge stays installed and starts working once the server runs.

When the snap can't find the socket, the client shows a "Connect the snap to
your Rex server" screen with the command and a Copy button, instead of the
usual "Rex server isn't installed" screen.

### What works and what doesn't

| Feature | In the snap |
| --- | --- |
| Local server, once the bridge is set up | Works |
| Remote servers over `http://`, `https://` or Tailscale | Works |
| `ssh://` servers | Needs `sudo snap connect rex-community:ssh-keys` so the bundled `ssh` can read `~/.ssh`. `known_hosts` stays read-only, `ProxyCommand` helpers from the host don't run, and only agents whose socket the snap can reach work. |
| Starting or stopping the local server | Not possible; use `rex server start` / `stop` on the host. The client says so. |
| Port forwarding when clicking a remote URL (`rex forward`) | Not possible; the client says so. |
| Agent integrations (`rex skill`) | Not possible; the client says so. |
| Omarchy theme sync | Native package only; see [Omarchy and Arch Linux](../README.md#omarchy-and-arch-linux-native-no-snap). |
| Hyprland corners, Ghostty font size, GNOME font | Not available: they read dotfiles or run host commands. Built-in themes, imported themes and the font settings still work. |
| Notifications, opening links, clipboard | Work through the `desktop` interface and portals. Checked in the sandbox: `Notify` is accepted, with the snap's icon path and OSC 9 messages. |
| Notification sounds | The snap ships the freedesktop sound theme and `paplay`, which plays through the host's PulseAudio or PipeWire server (`audio-playback`). |
| Settings and custom themes | Kept in `~/snap/rex-community/current/.config/rex-community/`, separate from a non-snap install. |

## Build choices

### Base: `core26`

The app needs Qt 6.9+ and Rust 1.90+. `core24` has Qt 6.4 and Rust 1.75, and
the `kde-neon-6` extension doesn't support `core26`. `core26` (Ubuntu 26.04)
has Qt 6.10.2 and Rust 1.93.1 in the archive, so the snap stages Qt from there.

`usr/bin/qt.conf` points Qt at the staged plugins and QML modules, and the app
sets `LD_LIBRARY_PATH` to the staged libraries, plus their `libproxy`
subfolder: libproxy (pulled in by Qt Network) has its backend's host path
baked in. The `gpu` extension supplies Mesa and the GPU drivers from the
`mesa-2604` snap instead of bundling them. Mesa's LLVM and Z3 are left out,
since nothing else uses them; that halves the snap.

Fonts need help too. The host's `/etc/fonts/conf.d` links into
`/usr/share/fontconfig`, which in the snap is core26's and empty, and `$HOME`
is remapped, so fontconfig would find no aliases ("monospace" turns into
FreeSerif) and none of the user's fonts. The launcher writes a fontconfig file
that uses the snap's own `conf.d`, the host font folders including
`~/.local/share/fonts`, and the user's `~/.config/fontconfig`.

Two runtime links are the launcher's job, not snapd's. The snap's
`XDG_RUNTIME_DIR` is `/run/user/$UID/snap.rex-community`, but the compositor's
Wayland socket and the PulseAudio socket are one level up. Without help, Qt
can't find Wayland and quietly falls back to X11 through XWayland, and paplay
finds no server. The launcher links `wayland-0` into the snap's runtime
directory, as snapcraft's `desktop-launch` does, and sets `PULSE_SERVER`.

The `gpu` extension provides Mesa, but not the permission to use the GPU:
the `opengl` plug does that. Without it, AppArmor stops Mesa reading the
device's ids under `/sys` and Qt draws in software.

The build needs `lld`: with GNU `ld.bfd`, the Qt libraries come too early on
the link line and QtDBus symbols go missing.

### Rust and Zig

- **Rust:** `rustc` and `cargo` from the `core26` archive, with
  `cargo build --locked`. If the MSRV goes above 1.93, switch to the
  Snapcraft `rust` plugin or `rustup`.
- **Zig:** `libghostty-vt` 1.0.2 needs Zig 0.17+, newer than Ubuntu 26.04's.
  A build-only `zig` part downloads the pinned Zig 0.17.1 tarball and checks
  its SHA-256, matching `packaging/arch/PKGBUILD`. It isn't shipped.

### Licenses

The snap installs the notices under `$SNAP/usr/share/doc/rex-community/`:
`LICENSE`, `lucide-ISC.txt`, `feather-MIT.txt`, and `libghostty-vt/` with the
notices of its statically linked dependencies.

## Building and testing locally

Needs Snapcraft 9 and LXD.

```sh
sudo snap install snapcraft --classic
snapcraft pack
sudo snap install ./rex-community_*.snap --dangerous
sh /snap/rex-community/current/bin/rex-host-bridge
rex-community
```

Test on Wayland and on X11 (`QT_QPA_PLATFORM=xcb`), with the bridge set up and
without it, against a remote server, and click a link to check it opens in the
host browser.

## Release checklist

1. **Review the program glyphs.** `app/qml/Glyphs.js` and
   `app/resources/glyphs/*.svg` come from Rex for Mac; decide before a public
   release whether they can ship.
2. **Register the name:**
   ```sh
   snapcraft login
   snapcraft register rex-community
   ```
3. **Upload to edge and test it from the store:**
   ```sh
   snapcraft upload --release=edge rex-community_<version>_amd64.snap
   sudo snap install rex-community --edge
   ```
   Then promote: `snapcraft release rex-community <revision> candidate`, then
   `stable`.
4. **CI publishing (optional).** Store a token as the GitHub secret
   `SNAPCRAFT_STORE_CREDENTIALS`:
   ```sh
   snapcraft export-login --snaps=rex-community \
     --acls=package_access,package_push,package_release,package_update -
   ```
   `.github/workflows/snap.yml` builds on pushes to `main` and on `v*` tags,
   and publishes tags to `candidate` when the secret is set.
5. **Store listing.** On snapcraft.io, check the title, icon, screenshots and
   that the description keeps the disclaimer: unofficial, until Superlogical
   ships an official client; not affiliated with or endorsed by Superlogical;
   client only, no Rex server bundled. Mention the one-time bridge command.
