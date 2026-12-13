#!/usr/bin/env bash
# Run inside a fresh Arch Linux or Arch Linux ARM container of the target arch.
# /source contains the PKGBUILD and source archive, and /dist receives the package.
set -euo pipefail

arch=$1
test "$(uname -m)" = "$arch"
export LANG=C.UTF-8

if [[ $arch == aarch64 ]]; then
  # The upstream rootfs ships HTTP mirrors and an uninitialized local keyring.
  printf 'Server = https://de3.mirror.archlinuxarm.org/$arch/$repo\n' > /etc/pacman.d/mirrorlist
  # Docker's default seccomp profile blocks pacman's Landlock calls. Match
  # the official x86_64 image: turn off only the downloader's filesystem
  # sandbox inside this container. Package signatures are still checked.
  if ! grep -Fxq 'DisableSandboxFilesystem' /etc/pacman.conf; then
    sed -i '/^\[options\]/a DisableSandboxFilesystem' /etc/pacman.conf
  fi
  pacman-key --init
  pacman-key --populate archlinuxarm
  pacman -Sy --noconfirm --needed archlinuxarm-keyring
else
  pacman -Sy --noconfirm --needed archlinux-keyring
fi
pacman -Su --noconfirm --needed base-devel sudo curl zstd

# Arch Linux ARM defaults to .pkg.tar.xz. Use the same release asset format
# on both architectures, without changing defaults on users' machines.
printf "\nPKGEXT='.pkg.tar.zst'\n" >> /etc/makepkg.conf

useradd --create-home builder
printf 'builder ALL=(root) NOPASSWD: /usr/bin/pacman\n' > /etc/sudoers.d/rex-build
chmod 0440 /etc/sudoers.d/rex-build
cd /home/builder
cp /source/PKGBUILD /source/*.tar.gz .
chown builder:builder PKGBUILD ./*.tar.gz
runuser -u builder -- makepkg --syncdeps --noconfirm

shopt -s nullglob
packages=(rex-community-*"-$arch.pkg.tar.zst")
if (( ${#packages[@]} != 1 )); then
  printf 'Expected one %s .pkg.tar.zst package. makepkg paths:\n' "$arch" >&2
  runuser -u builder -- makepkg --packagelist >&2
  exit 1
fi
pacman -U --noconfirm "${packages[0]}"

# Catch a wrong architecture, missing runtime libraries or a broken QML load
# before attaching the package to a release. No display or Rex server needed.
runuser -u builder -- bash -euc '
  runtime=$(mktemp -d)
  trap '\''rm -rf "$runtime"'\'' EXIT
  export XDG_RUNTIME_DIR="$runtime" REX_SERVER="$runtime/unused.sock"
  export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
  timeout 45s rex-community --screenshot="$runtime/window.png" --screenshot-delay=1500
  test -s "$runtime/window.png"
'
install -m 644 "${packages[0]}" /dist/
