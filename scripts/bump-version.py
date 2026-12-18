#!/usr/bin/env python3
"""Bump MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml.

increment: patch (default), minor, major, build, none
"""

import re
import sys
from pathlib import Path

increment = (sys.argv[1] if len(sys.argv) > 1 else "patch").strip().lower()
path = Path("project.yml")
text = path.read_text()
version_match = re.search(r'(MARKETING_VERSION:\s*")([^"]+)(")', text)
build_match = re.search(r'(CURRENT_PROJECT_VERSION:\s*")(\d+)(")', text)
if not version_match or not build_match:
    sys.exit("error: MARKETING_VERSION or CURRENT_PROJECT_VERSION missing in project.yml")

version = version_match.group(2)
build = int(build_match.group(2))
if increment == "none":
    print(f"Keeping v{version} (build {build}) [increment=none]")
    sys.exit(0)

parts = [int(piece) for piece in version.split(".")]
while len(parts) < 3:
    parts.append(0)
major, minor, patch = parts[0], parts[1], parts[2]

if increment.startswith("maj"):
    major += 1
    minor = 0
    patch = 0
elif increment.startswith("min"):
    minor += 1
    patch = 0
elif increment == "build":
    pass
elif increment.startswith("pat") or increment == "":
    patch += 1
else:
    print(f"unknown increment {increment!r}; treating as patch", file=sys.stderr)
    patch += 1

new_version = f"{major}.{minor}.{patch}"
build += 1
text = (
    text[: version_match.start()]
    + version_match.group(1)
    + new_version
    + version_match.group(3)
    + text[version_match.end() :]
)
text, count = re.subn(
    r'(CURRENT_PROJECT_VERSION:\s*")\d+(")',
    rf"\g<1>{build}\2",
    text,
    count=1,
)
if count != 1:
    sys.exit("error: failed to update CURRENT_PROJECT_VERSION")
path.write_text(text)
print(f"Bumped to v{new_version} (build {build}) [increment={increment}]")
