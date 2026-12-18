#!/usr/bin/env bash
# Regenerates StandOut.xcodeproj and restores the Icon Composer file type.
# XcodeGen 2.49 writes wrapper.icon, which actool ignores.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate

python3 - << 'PY'
from pathlib import Path
import re
import sys

path = Path("StandOut.xcodeproj/project.pbxproj")
text = path.read_text()
updated, count = re.subn(
    r"(lastKnownFileType = )[^;]+(; path = StandOut\.icon;)",
    r"\1folder.iconcomposer.icon\2",
    text,
    count=1,
)
if count != 1:
    sys.exit("error: could not find the StandOut.icon file reference to patch")
path.write_text(updated)
print("StandOut.icon lastKnownFileType = folder.iconcomposer.icon")
PY
