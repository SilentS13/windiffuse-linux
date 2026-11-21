#!/usr/bin/env bash
# Recompile the QSB shaders from source. Prebuilt .qsb files are committed,
# so this is only needed after editing a .frag.
set -euo pipefail

REPO="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"

QSB="$(command -v qsb 2>/dev/null || true)"
if [[ -z "$QSB" ]]; then
  for candidate in /usr/lib/qt6/bin/qsb /usr/lib64/qt6/bin/qsb; do
    [[ -x "$candidate" ]] && QSB="$candidate" && break
  done
fi
[[ -n "$QSB" ]] || {
  echo "build-shaders: qsb not found (install qt6-shadertools / qt6-declarative-dev-tools)" >&2
  exit 1
}

for src in "$REPO"/shell/shaders/*.frag; do
  out="$src.qsb"
  echo "compiling $(basename "$src")"
  "$QSB" --qt6 -o "$out" "$src"
done
