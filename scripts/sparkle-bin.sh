#!/usr/bin/env bash
# Prints the directory that contains generate_appcast and generate_keys.
# Uses SPARKLE_BIN, then ~/Tools/Sparkle/bin, then a gitignored copy of Sparkle 2.11.0.
set -euo pipefail

if [[ -n "${SPARKLE_BIN:-}" && -x "${SPARKLE_BIN}/generate_appcast" ]]; then
  echo "$SPARKLE_BIN"
  exit 0
fi

if [[ -x "$HOME/Tools/Sparkle/bin/generate_appcast" ]]; then
  echo "$HOME/Tools/Sparkle/bin"
  exit 0
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/.sparkle-tools"
VERSION="${SPARKLE_VERSION:-2.11.0}"

if [[ ! -x "$DEST/bin/generate_appcast" || ! -x "$DEST/bin/generate_keys" ]]; then
  mkdir -p "$DEST"
  archive="$DEST/Sparkle-${VERSION}.tar.xz"
  curl -fsSL -o "$archive" \
    "https://github.com/sparkle-project/Sparkle/releases/download/${VERSION}/Sparkle-${VERSION}.tar.xz"
  tar -xJf "$archive" -C "$DEST"
  rm -f "$archive"
fi

echo "$DEST/bin"
