#!/usr/bin/env bash
# Print one version's section from CHANGELOG.md.
# Usage: changelog-section.sh VERSION [CHANGELOG.md]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?version}"
CHANGELOG="${2:-CHANGELOG.md}"

if [[ ! -f "$CHANGELOG" ]]; then
  echo "error: changelog not found: $CHANGELOG" >&2
  exit 1
fi

python3 - "$CHANGELOG" "$VERSION" <<'PY'
import re
import sys

path, version = sys.argv[1], sys.argv[2]
lines = open(path, encoding="utf-8").read().splitlines()
heading = re.compile(rf"^#{{1,3}}\s+{re.escape(version)}\s*$")
section_heading = re.compile(r"^(#{1,3})\s+")

start = None
for i, line in enumerate(lines):
    if heading.match(line.strip()):
        start = i
        break

if start is None:
    print(f"error: no CHANGELOG.md section for {version}", file=sys.stderr)
    sys.exit(1)

body = [lines[start]]
for line in lines[start + 1 :]:
    if section_heading.match(line.strip()):
        break
    body.append(line)

text = "\n".join(body).strip()
if not text:
    print(f"error: CHANGELOG.md section for {version} is empty", file=sys.stderr)
    sys.exit(1)
print(text)
PY
