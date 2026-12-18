#!/usr/bin/env bash
# Notarize build/StandOut.app, zip it without AppleDouble files, write
# standout.xml, and upload the archive, release notes, and feed to S3.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="${SPARKLE_APP:-$PWD/build/StandOut.app}"
UPDATES="${SPARKLE_UPDATES_DIR:-$PWD/build/updates}"
BUCKET="${SPARKLE_S3_BUCKET:-standout-updates}"
REGION="${SPARKLE_S3_REGION:-us-east-1}"
DIST_ID="${CLOUDFRONT_DISTRIBUTION_ID:-}"
FEED="${SPARKLE_FEED_URL:-https://updates.brettterpstra.com/standout.xml}"
APPCAST="${SPARKLE_APPCAST:-standout.xml}"
ACCOUNT="${SPARKLE_KEY_ACCOUNT:-standout}"
# Same notarization credentials as Marked (scripts/ship.rb).
# NOTARY_PROFILE, when set, uses a keychain profile instead of the API key.
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
ASC_KEY_ID="${MARKED_ASC_KEY_ID:-37H83Y9RS8}"
ASC_ISSUER_ID="${MARKED_ASC_ISSUER_ID:-69a6de6e-90ca-47e3-e053-5b8c7c11a4d1}"
ASC_KEY_PATH="${MARKED_ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
ASC_KEY_PATH="${ASC_KEY_PATH/#\~/$HOME}"
DOWNLOAD_PREFIX="${SPARKLE_DOWNLOAD_PREFIX:-https://updates.brettterpstra.com/}"
NOTES_PREFIX="${SPARKLE_NOTES_PREFIX:-https://updates.brettterpstra.com/release-notes/}"
DOWNLOAD_PREFIX="${DOWNLOAD_PREFIX%/}/"
NOTES_PREFIX="${NOTES_PREFIX%/}/"

aws_cli() {
  if [[ -n "${AWS_PROFILE:-}" ]]; then
    aws --profile "$AWS_PROFILE" "$@"
  else
    aws "$@"
  fi
}

if [[ ! -d "$APP/Contents" ]]; then
  echo "error: missing $APP" >&2
  echo "Build the release first (Deploy does this)." >&2
  exit 1
fi

PUB=$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist" 2>/dev/null || true)
if [[ -z "$PUB" || "$PUB" == '$(SU_PUBLIC_ED_KEY)' ]]; then
  echo "error: this build has no Sparkle public key." >&2
  echo "Run: howzit -r 'set up sparkle keys'" >&2
  echo "Then run Deploy again with -- none so the version is not bumped twice." >&2
  exit 1
fi

SPARKLE_BIN="$("$(dirname "$0")/sparkle-bin.sh")"
if [[ ! -x "$SPARKLE_BIN/generate_appcast" ]]; then
  echo "error: missing generate_appcast in $SPARKLE_BIN" >&2
  exit 1
fi

if [[ -z "$NOTARY_PROFILE" && ! -f "$ASC_KEY_PATH" ]]; then
  echo "error: App Store Connect key not found: $ASC_KEY_PATH" >&2
  echo "This is the same key Marked uses. Override with MARKED_ASC_KEY_PATH," >&2
  echo "MARKED_ASC_KEY_ID, and MARKED_ASC_ISSUER_ID, or set NOTARY_PROFILE." >&2
  exit 1
fi

if ! command -v changelog >/dev/null 2>&1; then
  echo "error: changelog is not on PATH" >&2
  exit 1
fi
if ! command -v apex >/dev/null 2>&1; then
  echo "error: apex is not on PATH" >&2
  exit 1
fi

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")
ZIP_NAME="StandOut-${VERSION}.zip"
mkdir -p "$UPDATES/release-notes"
ZIP_PATH="$UPDATES/$ZIP_NAME"
NOTES_MD="$UPDATES/release-notes/StandOut-${VERSION}.md"
NOTES_HTML="$UPDATES/release-notes/StandOut-${VERSION}.html"
NOTES_FOR_APPCAST="$UPDATES/StandOut-${VERSION}.html"
NOTES_CSS="$PWD/scripts/sparkle_release_notes.css"

if [[ ! -f "$NOTES_CSS" ]]; then
  echo "error: missing $NOTES_CSS" >&2
  exit 1
fi

echo "→ app:     $APP"
echo "→ version: $VERSION (build $BUILD)"
echo "→ zip:     $ZIP_PATH"
echo "→ feed:    $FEED"
echo "→ bucket:  s3://$BUCKET/"

if [[ ! -f "$NOTES_MD" ]]; then
  : > "$NOTES_MD"
  echo "→ populating $NOTES_MD with changelog -u"
  changelog -u "$NOTES_MD" -v "$VERSION" StandOut
  NOTES_TMP=$(mktemp)
  python3 - "$NOTES_MD" "$NOTES_TMP" "$VERSION" <<'PY'
import pathlib
import re
import sys

src, dest, version = sys.argv[1:]
text = pathlib.Path(src).read_text()
lines = text.splitlines()
# Drop the changelog version heading and its date so the notes open with the app title.
cleaned = []
skipped_heading = False
for line in lines:
    stripped = line.strip()
    if not skipped_heading and re.match(rf"^#{{1,3}}\s+{re.escape(version)}\s*$", stripped):
        skipped_heading = True
        continue
    if skipped_heading and not any(item.strip() for item in cleaned):
        if not stripped or re.match(r"^\d{4}-\d{2}-\d{2}(\s+\d{2}:\d{2})?$", stripped):
            continue
    cleaned.append(line)
body = "\n".join(cleaned).strip()
out = f"# StandOut {version}\n"
if body:
    out += f"\n{body}\n"
else:
    out += "\n"
pathlib.Path(dest).write_text(out)
PY
  mv "$NOTES_TMP" "$NOTES_MD"
else
  echo "→ reusing $NOTES_MD"
fi

if [[ "${SKIP_EDITOR_WAIT:-}" == "1" ]]; then
  echo "→ SKIP_EDITOR_WAIT=1 — using $NOTES_MD"
else
  echo "→ edit release notes, then save and close the editor: $NOTES_MD"
  if command -v cursor >/dev/null 2>&1; then
    cursor -w "$NOTES_MD"
  elif command -v code >/dev/null 2>&1; then
    code -w "$NOTES_MD"
  else
    echo "warning: no cursor or code on PATH; continuing with $NOTES_MD" >&2
  fi
fi

if [[ ! -s "$NOTES_MD" ]]; then
  echo "error: release notes Markdown is empty: $NOTES_MD" >&2
  exit 1
fi

echo "→ rendering release notes with Apex"
apex -m gfm -s --embed-css --css "$NOTES_CSS" \
  --meta "title=StandOut ${VERSION}" \
  -o "$NOTES_HTML" "$NOTES_MD"
cp "$NOTES_HTML" "$NOTES_FOR_APPCAST"

if ! grep -qi '<!DOCTYPE' "$NOTES_HTML" || ! grep -qi '<body' "$NOTES_HTML"; then
  echo "error: release notes must be a full HTML document (DOCTYPE and body)." >&2
  exit 1
fi

echo "→ stripping extended attributes"
xattr -cr "$APP"

require_developer_id() {
  local item="$1"
  local info
  info=$(/usr/bin/codesign -dv --verbose=2 "$item" 2>&1)
  if grep -q 'Signature=adhoc' <<<"$info" \
    || ! grep -q 'Authority=Developer ID Application' <<<"$info" \
    || ! grep -q 'Timestamp=' <<<"$info"; then
    echo "error: $item is not Developer ID signed with a secure timestamp." >&2
    echo "Rebuild the release so Sparkle's helpers are signed, then publish again." >&2
    exit 1
  fi
}

SPARKLE_BUNDLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
require_developer_id "$SPARKLE_BUNDLE/XPCServices/Downloader.xpc"
require_developer_id "$SPARKLE_BUNDLE/XPCServices/Installer.xpc"
require_developer_id "$SPARKLE_BUNDLE/Autoupdate"
require_developer_id "$SPARKLE_BUNDLE/Updater.app"
require_developer_id "$APP/Contents/Frameworks/Sparkle.framework"
require_developer_id "$APP"

notary_auth=()
if [[ -n "$NOTARY_PROFILE" ]]; then
  notary_auth=(--keychain-profile "$NOTARY_PROFILE")
else
  notary_auth=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
fi

NOTARY_DIR=$(mktemp -d)
trap 'rm -rf "$NOTARY_DIR"' EXIT
NOTARY_ZIP="$NOTARY_DIR/$ZIP_NAME"
echo "→ zipping for notarization"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP" "$NOTARY_ZIP"
if [[ -n "$NOTARY_PROFILE" ]]; then
  echo "→ notarizing (profile $NOTARY_PROFILE)"
else
  echo "→ notarizing (App Store Connect key $ASC_KEY_ID)"
fi
NOTARY_JSON="$NOTARY_DIR/notary.json"
set +e
xcrun notarytool submit "$NOTARY_ZIP" "${notary_auth[@]}" --wait \
  --output-format json > "$NOTARY_JSON"
NOTARY_RC=$?
set -e
cat "$NOTARY_JSON"
NOTARY_STATUS=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$NOTARY_JSON" 2>/dev/null || true)
NOTARY_ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$NOTARY_JSON" 2>/dev/null || true)
if [[ "$NOTARY_RC" -ne 0 || "$NOTARY_STATUS" != "Accepted" ]]; then
  echo "error: notarization status is ${NOTARY_STATUS:-unknown}." >&2
  if [[ -n "$NOTARY_ID" ]]; then
    echo "→ notarization log $NOTARY_ID" >&2
    xcrun notarytool log "$NOTARY_ID" "${notary_auth[@]}" >&2 || true
  fi
  exit 1
fi
echo "→ stapling"
xcrun stapler staple "$APP"

echo "→ zipping stapled app"
rm -f "$ZIP_PATH"
xattr -cr "$APP"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP_PATH"

echo "→ verifying zip"
APPLEDOUBLE=$(/usr/bin/zipinfo -1 "$ZIP_PATH" | awk -F/ '!/^__MACOSX\// && $NF ~ /^\._/')
if [[ -n "$APPLEDOUBLE" ]]; then
  echo "error: zip has AppleDouble (._) entries outside __MACOSX/:" >&2
  printf '%s\n' "$APPLEDOUBLE" | head -n 10 >&2
  exit 1
fi
VERIFY_DIR="$NOTARY_DIR/unzipped"
mkdir -p "$VERIFY_DIR"
/usr/bin/ditto -x -k "$ZIP_PATH" "$VERIFY_DIR"
VERIFY_APP="$VERIFY_DIR/$(basename "$APP")"
if [[ ! -d "$VERIFY_APP" ]]; then
  echo "error: zip did not contain $(basename "$APP") at the root" >&2
  exit 1
fi
/usr/bin/codesign --verify --deep --strict "$VERIFY_APP"
SPARKLE_CURRENT="$VERIFY_APP/Contents/Frameworks/Sparkle.framework/Versions/Current"
if [[ -e "$SPARKLE_CURRENT" && ! -L "$SPARKLE_CURRENT" ]]; then
  echo "error: Sparkle.framework/Versions/Current must stay a symlink" >&2
  exit 1
fi
xcrun stapler validate "$VERIFY_APP"

echo "→ generate_appcast"
"$SPARKLE_BIN/generate_appcast" \
  --account "$ACCOUNT" \
  --download-url-prefix "$DOWNLOAD_PREFIX" \
  --release-notes-url-prefix "$NOTES_PREFIX" \
  -o "$UPDATES/$APPCAST" \
  "$UPDATES"
rm -f "$NOTES_FOR_APPCAST"

if [[ ! -f "$UPDATES/$APPCAST" ]]; then
  echo "error: generate_appcast did not write $UPDATES/$APPCAST" >&2
  exit 1
fi

echo "→ uploading archives"
aws_cli s3 sync "$UPDATES/" "s3://$BUCKET/" \
  --region "$REGION" \
  --exclude ".DS_Store" \
  --exclude "*.html" \
  --exclude "*.md" \
  --exclude "$APPCAST" \
  --exclude "old_updates/*" \
  --exclude "release-notes/*" \
  --cache-control "public,max-age=31536000,immutable"

echo "→ uploading release notes"
aws_cli s3 cp "$NOTES_HTML" \
  "s3://$BUCKET/release-notes/StandOut-${VERSION}.html" \
  --region "$REGION" \
  --cache-control "public,max-age=300" \
  --content-type "text/html; charset=utf-8"

echo "→ uploading $APPCAST"
aws_cli s3 cp "$UPDATES/$APPCAST" "s3://$BUCKET/$APPCAST" \
  --region "$REGION" \
  --cache-control "public,max-age=60" \
  --content-type "application/xml"

if [[ -z "$DIST_ID" || "$DIST_ID" == "NONE" ]]; then
  echo "→ no CloudFront distribution id yet; skipped invalidation"
  echo "  Set cloudfront_id in buildnotes.md after the distribution exists."
else
  echo "→ invalidating CloudFront $DIST_ID"
  aws_cli cloudfront create-invalidation \
    --distribution-id "$DIST_ID" \
    --paths "/$APPCAST" "/$ZIP_NAME" "/release-notes/*" "/*.delta"
fi

echo "→ published StandOut ${VERSION} (build ${BUILD})"
echo "  $FEED"
if curl -fsSIL "$FEED" >/dev/null 2>&1; then
  curl -fsSIL "$FEED" | head -n 15
else
  echo "warning: $FEED is not reachable yet. Finish DNS, then run Verify Sparkle feed." >&2
fi
