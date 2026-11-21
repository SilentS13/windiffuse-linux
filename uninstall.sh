#!/usr/bin/env bash
# Remove an installed copy of Diffuse for Linux.
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
DATA_DIR="$PREFIX/share/diffuse"
BIN_LINK="$PREFIX/bin/diffuse"

die() { echo "uninstall: $*" >&2; exit 1; }

[[ -n "$PREFIX" && "$PREFIX" != "/" ]] || die "refusing to use prefix '$PREFIX'"

if pgrep -f "qs -p $DATA_DIR/shell" >/dev/null 2>&1; then
  die "Diffuse is running; stop it first (pkill -f 'qs -p $DATA_DIR/shell')"
fi

rm -f "$BIN_LINK"
rm -rf "$DATA_DIR"

if [[ "${1:-}" == "--purge" ]]; then
  rm -rf "${XDG_CONFIG_HOME:-$HOME/.config}/diffuse"
  echo "Removed $DATA_DIR and the config directory."
else
  echo "Removed $DATA_DIR."
  echo "Config kept at ${XDG_CONFIG_HOME:-$HOME/.config}/diffuse (use --purge to delete)."
fi
