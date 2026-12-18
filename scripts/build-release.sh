#!/usr/bin/env bash
# Release build with Developer ID signing and the hardened runtime.
# Debug builds stay unsigned. This is the build Deploy publishes.
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' \
    | head -n 1)
fi
if [[ -z "$IDENTITY" ]]; then
  echo "error: no Developer ID Application identity in the keychain." >&2
  echo "Install a Developer ID certificate, or set SIGN_IDENTITY." >&2
  exit 1
fi
TEAM=$(printf '%s' "$IDENTITY" | sed -n 's/.*(\([^)]*\)).*/\1/p')
if [[ -z "$TEAM" ]]; then
  echo "error: could not read the team id from: $IDENTITY" >&2
  exit 1
fi

echo "→ signing identity: $IDENTITY"
mkdir -p build
xcodebuild \
  -project StandOut.xcodeproj \
  -scheme StandOut \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  build \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$IDENTITY" \
  DEVELOPMENT_TEAM="$TEAM" \
  ENABLE_HARDENED_RUNTIME=YES \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  OTHER_CODE_SIGN_FLAGS="--timestamp"

BUILT="build/DerivedData/Build/Products/Release/StandOut.app"
if [[ ! -d "$BUILT" ]]; then
  echo "error: xcodebuild did not produce $BUILT" >&2
  exit 1
fi

rm -rf build/StandOut.app
ditto "$BUILT" build/StandOut.app
./scripts/sign-release.sh build/StandOut.app "$IDENTITY"
echo "→ build/StandOut.app"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/StandOut.app/Contents/Info.plist
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' build/StandOut.app/Contents/Info.plist
