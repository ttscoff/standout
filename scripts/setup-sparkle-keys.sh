#!/usr/bin/env bash
# Creates or reuses the EdDSA key in the login keychain (account: standout)
# and writes the public key into Config/SparklePublicEDKey.xcconfig.
# The private key is never written into the repo.
set -euo pipefail
cd "$(dirname "$0")/.."

ACCOUNT="${SPARKLE_KEY_ACCOUNT:-standout}"
XCCONFIG="Config/SparklePublicEDKey.xcconfig"
BIN="$("./scripts/sparkle-bin.sh")"

if [[ ! -x "$BIN/generate_keys" ]]; then
  echo "error: missing $BIN/generate_keys" >&2
  exit 1
fi

if ! "$BIN/generate_keys" --account "$ACCOUNT" -p >/dev/null 2>&1; then
  echo "→ creating a Sparkle EdDSA key in the login keychain (account $ACCOUNT)"
  echo "  Allow the keychain prompt. The private key stays in the keychain."
  "$BIN/generate_keys" --account "$ACCOUNT"
fi

PUB=$("$BIN/generate_keys" --account "$ACCOUNT" -p | tr -d '[:space:]')
if [[ -z "$PUB" ]]; then
  echo "error: no public key for keychain account '$ACCOUNT'" >&2
  exit 1
fi

cat > "$XCCONFIG" <<EOF
// Public EdDSA key for Sparkle. The private key stays in the login keychain
// under the account "$ACCOUNT" (generate_keys / generate_appcast --account $ACCOUNT).
// Do not put the private key in this file.
SU_PUBLIC_ED_KEY = $PUB
EOF

echo "Wrote $XCCONFIG"
echo "SUPublicEDKey = $PUB"
echo "The next release build bakes this key into the app."
