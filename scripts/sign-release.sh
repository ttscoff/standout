#!/usr/bin/env bash
# Re-sign Sparkle's nested helpers, then the app.
# Xcode copies Sparkle.framework from the Swift package after the Embed Sparkle
# script, and that copy still has Sparkle's ad-hoc signatures. Notarization
# rejects those helpers unless they carry the Developer ID signature and a
# secure timestamp. Sign inside-out so the app seal matches the nested code.
set -euo pipefail

APP="${1:-}"
IDENTITY="${2:-}"
if [[ -z "$APP" || -z "$IDENTITY" ]]; then
  echo "usage: sign-release.sh APP IDENTITY" >&2
  exit 1
fi
if [[ ! -d "$APP/Contents" ]]; then
  echo "error: missing $APP" >&2
  exit 1
fi

FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
if [[ ! -d "$FRAMEWORK" ]]; then
  echo "error: missing $FRAMEWORK" >&2
  exit 1
fi

sign() {
  local item="$1"
  [[ -e "$item" ]] || return 0
  /usr/bin/codesign --force --options runtime --timestamp \
    --preserve-metadata=identifier,entitlements \
    --sign "$IDENTITY" "$item"
}

require_developer_id() {
  local item="$1"
  local info
  info=$(/usr/bin/codesign -dv --verbose=2 "$item" 2>&1)
  if grep -q 'Signature=adhoc' <<<"$info"; then
    echo "error: $item is ad-hoc signed" >&2
    exit 1
  fi
  if ! grep -q 'Authority=Developer ID Application' <<<"$info"; then
    echo "error: $item is not signed with Developer ID" >&2
    exit 1
  fi
  if ! grep -q 'Timestamp=' <<<"$info"; then
    echo "error: $item has no secure timestamp" >&2
    exit 1
  fi
}

BUNDLE="$FRAMEWORK/Versions/B"
echo "→ signing Sparkle helpers"
sign "$BUNDLE/XPCServices/Downloader.xpc"
sign "$BUNDLE/XPCServices/Installer.xpc"
sign "$BUNDLE/Autoupdate"
sign "$BUNDLE/Updater.app"
sign "$FRAMEWORK"
HELPER="$APP/Contents/Library/LoginItems/StandOutQuickEntry.app"
if [[ ! -d "$HELPER" ]]; then
  echo "error: missing $HELPER" >&2
  exit 1
fi
echo "→ signing Quick Entry helper"
sign "$HELPER"
require_developer_id "$HELPER"
sign "$APP"

require_developer_id "$BUNDLE/XPCServices/Downloader.xpc"
require_developer_id "$BUNDLE/XPCServices/Installer.xpc"
require_developer_id "$BUNDLE/Autoupdate"
require_developer_id "$BUNDLE/Updater.app"
require_developer_id "$FRAMEWORK"
require_developer_id "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"
