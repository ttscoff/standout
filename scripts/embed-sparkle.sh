#!/usr/bin/env bash
# XcodeGen's embed step looks for a file named Sparkle-product, which this
# binary package never produces. Copy Sparkle.framework in ourselves.
# Xcode also copies the package framework into the app. The Embed Sparkle
# phase lists that copy as an input, so this script runs after Xcode's copy.
# Developer ID signing of Sparkle's helpers happens in sign-release.sh
# after the Xcode build finishes.
set -euo pipefail

framework="${BUILT_PRODUCTS_DIR}/Sparkle.framework"
dest="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
if [[ ! -d "$framework" ]]; then
  echo "error: missing $framework" >&2
  exit 1
fi

mkdir -p "$dest"
rm -rf "$dest/Sparkle.framework"
ditto "$framework" "$dest/Sparkle.framework"
