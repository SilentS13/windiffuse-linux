#!/usr/bin/env bash
# Download and install the latest Diffuse for Linux release.
#
#   curl -fsSL https://raw.githubusercontent.com/SilentS13/windiffuse-for-pond-linux/main/packaging/install-latest.sh | bash
#   PREFIX=/usr/local bash install-latest.sh
set -euo pipefail

REPO="SilentS13/windiffuse-for-pond-linux"
PREFIX="${PREFIX:-$HOME/.local}"
BASE="https://github.com/$REPO/releases/latest/download"

say() { printf 'diffuse-install: %s\n' "$*"; }
die() { printf 'diffuse-install: error: %s\n' "$*" >&2; exit 1; }

[[ "$PREFIX" != "/" ]] || die "refusing to install into /"

dep_hint() {
  if command -v pacman >/dev/null 2>&1; then
    echo "  sudo pacman -S quickshell python-numpy pulseaudio-utils"
  elif command -v dnf >/dev/null 2>&1; then
    echo "  sudo dnf install quickshell python3-numpy pulseaudio-utils  # quickshell may need a COPR"
  elif command -v apt >/dev/null 2>&1; then
    echo "  sudo apt install quickshell python3-numpy pulseaudio-utils  # quickshell may need a source build"
  else
    echo "  install Quickshell from https://quickshell.org"
  fi
}

command -v qs >/dev/null 2>&1 || {
  say "Quickshell (qs) is required and was not found. Install it first:"
  dep_hint
  exit 1
}

for tool in tar sha256sum; do
  command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool"
done

fetch() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$1" -o "$2"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$2" "$1"
  else
    die "need curl or wget to download the release"
  fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

say "downloading the latest release"
fetch "$BASE/diffuse-linux.tar.gz" "$tmp/diffuse-linux.tar.gz"
fetch "$BASE/checksums.txt" "$tmp/checksums.txt"

say "verifying checksum"
grep ' diffuse-linux\.tar\.gz$' "$tmp/checksums.txt" > "$tmp/expected" \
  || die "checksums.txt has no entry for diffuse-linux.tar.gz"
(cd "$tmp" && sha256sum -c expected)

mkdir -p "$tmp/src"
tar -xzf "$tmp/diffuse-linux.tar.gz" -C "$tmp/src" --strip-components=1

say "installing into $PREFIX"
PREFIX="$PREFIX" bash "$tmp/src/install.sh"

say "done. Run 'diffuse' to start, or see docs/install.md for autostart."
