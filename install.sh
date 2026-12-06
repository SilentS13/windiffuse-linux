#!/usr/bin/env bash
# Install Diffuse for Linux into $PREFIX (default: ~/.local).
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
DATA_DIR="$PREFIX/share/diffuse"
BIN_LINK="$PREFIX/bin/diffuse"
REPO="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"

die() { echo "install: $*" >&2; exit 1; }
warn() { echo "install: warning: $*" >&2; }

[[ -n "$PREFIX" && "$PREFIX" != "/" ]] || die "refusing to install into '$PREFIX'"
[[ -f "$REPO/shell/shell.qml" ]] || die "run this from a diffuse-linux checkout"
command -v qs >/dev/null 2>&1 || die "Quickshell (qs) is not installed (https://quickshell.org)"

desktop="${XDG_CURRENT_DESKTOP:-} ${XDG_SESSION_DESKTOP:-}"
shopt -s nocasematch
if [[ "$desktop" == *gnome* ]]; then
  warn "GNOME (mutter) does not implement wlr-layer-shell; Diffuse needs niri, Sway, Hyprland or river"
fi
shopt -u nocasematch

for shader in fade kawase lyricblur post warp; do
  [[ -f "$REPO/shell/shaders/$shader.frag.qsb" ]] \
    || die "missing $shader.frag.qsb; run ./build-shaders.sh first"
done

mkdir -p "$PREFIX/bin" "$DATA_DIR"

# Replace a previous copy of the shell.
rm -rf "$DATA_DIR/shell"
cp -R "$REPO/shell" "$DATA_DIR/shell"
install -m 755 "$REPO/bin/diffuse" "$DATA_DIR/diffuse"
ln -sfn "$DATA_DIR/diffuse" "$BIN_LINK"

if ! command -v parec >/dev/null 2>&1; then
  warn "parec not found; live beat detection will be unavailable (install pulseaudio-utils)"
fi
if ! python3 -c "import numpy" >/dev/null 2>&1; then
  warn "python3-numpy not found; live beat detection will be unavailable"
fi

echo
echo "Installed to $DATA_DIR"
echo "Launcher:   $BIN_LINK"
echo "Config:     ${XDG_CONFIG_HOME:-$HOME/.config}/diffuse/config.json"
echo
echo "Try it:  diffuse"
echo "Status:  diffuse status"
echo
echo "Autostart: see docs/install.md (niri spawn-at-startup, Hyprland exec-once,"
echo "or the systemd unit in contrib/diffuse.service)."
