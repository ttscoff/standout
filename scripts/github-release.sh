#!/usr/bin/env bash
# Push the version tag if needed, then create or update the GitHub release
# and attach StandOut.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."

DMG="${STANDOUT_DMG:-$PWD/build/StandOut.dmg}"
REPO="${GITHUB_REPO:-ttscoff/standout}"
VERSION=$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' project.yml | head -n 1)
if [[ -z "$VERSION" ]]; then
  echo "error: could not read MARKETING_VERSION from project.yml" >&2
  exit 1
fi

if [[ ! -f "$DMG" ]]; then
  echo "error: missing $DMG" >&2
  echo "Run Build disk image first." >&2
  exit 1
fi
if ! xcrun stapler validate "$DMG" >/dev/null 2>&1; then
  echo "error: $DMG is not stapled." >&2
  exit 1
fi
if ! git rev-parse -q --verify "refs/tags/$VERSION" >/dev/null; then
  echo "error: tag $VERSION does not exist. Run Tag release first." >&2
  exit 1
fi
if ! command -v gh >/dev/null 2>&1; then
  echo "error: gh is not on PATH" >&2
  exit 1
fi

echo "→ pushing $VERSION"
git push origin HEAD
git push origin "$VERSION"

NOTES=$(mktemp -t standout-release)
trap 'rm -f "$NOTES"' EXIT
echo "→ release notes from CHANGELOG.md $VERSION"
./scripts/changelog-section.sh "$VERSION" > "$NOTES"

if gh release view "$VERSION" --repo "$REPO" >/dev/null 2>&1; then
  echo "→ updating release $VERSION"
  gh release edit "$VERSION" --repo "$REPO" --title "StandOut $VERSION" --notes-file "$NOTES"
  gh release upload "$VERSION" "$DMG" --repo "$REPO" --clobber
else
  echo "→ creating release $VERSION"
  gh release create "$VERSION" "$DMG" \
    --repo "$REPO" \
    --title "StandOut $VERSION" \
    --notes-file "$NOTES" \
    --verify-tag
fi

echo "→ https://github.com/$REPO/releases/latest/download/StandOut.dmg"
