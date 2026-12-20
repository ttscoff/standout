#!/usr/bin/env bash
# Build a signed StandOut.dmg from the stapled app, then notarize and staple
# the disk image. DropDMG uses the StandOut configuration and layout.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="${SPARKLE_APP:-$PWD/build/StandOut.app}"
DMG="${STANDOUT_DMG:-$PWD/build/StandOut.dmg}"
DROP_DMG="${DROP_DMG:-/usr/local/bin/dropdmg}"
DROP_DMG_CONFIG="${DROP_DMG_CONFIG:-StandOut}"
IDENTITY="${DROP_DMG_SIGNING_IDENTITY:-2B5D394662FE3B73E4C809B52A850F0A3E10CB63}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
ASC_KEY_ID="${MARKED_ASC_KEY_ID:-37H83Y9RS8}"
ASC_ISSUER_ID="${MARKED_ASC_ISSUER_ID:-69a6de6e-90ca-47e3-e053-5b8c7c11a4d1}"
ASC_KEY_PATH="${MARKED_ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
ASC_KEY_PATH="${ASC_KEY_PATH/#\~/$HOME}"

if [[ ! -d "$APP/Contents" ]]; then
  echo "error: missing $APP" >&2
  echo "Build and publish the release first so the app is notarized and stapled." >&2
  exit 1
fi

if ! xcrun stapler validate "$APP" >/dev/null 2>&1; then
  echo "error: $APP is not stapled. Run Publish Sparkle update first." >&2
  exit 1
fi

if [[ ! -x "$DROP_DMG" ]]; then
  echo "error: DropDMG CLI not found at $DROP_DMG" >&2
  exit 1
fi

if [[ -z "$NOTARY_PROFILE" && ! -f "$ASC_KEY_PATH" ]]; then
  echo "error: App Store Connect key not found: $ASC_KEY_PATH" >&2
  echo "Override with MARKED_ASC_KEY_PATH, MARKED_ASC_KEY_ID, and MARKED_ASC_ISSUER_ID," >&2
  echo "or set NOTARY_PROFILE." >&2
  exit 1
fi

mkdir -p "$(dirname "$DMG")"
rm -f "$DMG" "$(dirname "$DMG")/StandOut_temp.dmg"

echo "→ DropDMG $DROP_DMG_CONFIG"
"$DROP_DMG" \
  --config-name "$DROP_DMG_CONFIG" \
  --signing-identity "$IDENTITY" \
  --base-name "StandOut.dmg" \
  --destination "$(dirname "$DMG")" \
  "$APP"

BUILT="$(dirname "$DMG")/StandOut.dmg"
if [[ ! -f "$BUILT" ]]; then
  echo "error: DropDMG did not write $BUILT" >&2
  exit 1
fi
if [[ "$BUILT" != "$DMG" ]]; then
  mv "$BUILT" "$DMG"
fi

notary_auth=()
if [[ -n "$NOTARY_PROFILE" ]]; then
  notary_auth=(--keychain-profile "$NOTARY_PROFILE")
else
  notary_auth=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
fi

NOTARY_DIR=$(mktemp -d)
trap 'rm -rf "$NOTARY_DIR"' EXIT
NOTARY_JSON="$NOTARY_DIR/notary.json"
echo "→ notarizing $DMG"
set +e
xcrun notarytool submit "$DMG" "${notary_auth[@]}" --wait \
  --output-format json > "$NOTARY_JSON"
NOTARY_RC=$?
set -e
cat "$NOTARY_JSON"
NOTARY_STATUS=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$NOTARY_JSON" 2>/dev/null || true)
NOTARY_ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$NOTARY_JSON" 2>/dev/null || true)
if [[ "$NOTARY_RC" -ne 0 || "$NOTARY_STATUS" != "Accepted" ]]; then
  echo "error: DMG notarization status is ${NOTARY_STATUS:-unknown}." >&2
  if [[ -n "$NOTARY_ID" ]]; then
    echo "→ notarization log $NOTARY_ID" >&2
    xcrun notarytool log "$NOTARY_ID" "${notary_auth[@]}" >&2 || true
  fi
  exit 1
fi

echo "→ stapling $DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
echo "→ $DMG"
