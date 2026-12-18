#!/bin/bash
# Developer tool: type-checks the AppKit sources on LINUX (where AppKit does not exist) against
# hand-written stand-in modules (AppKit.swift, UniformTypeIdentifiers.swift). It catches Swift
# errors in Ktav's own code; it cannot prove the real AppKit signatures match. Not needed on a Mac.
#
# Usage: dev/linux-typecheck/check.sh   (needs a Swift 5.9+ toolchain for Linux on PATH)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/mods" "$WORK/app" "$WORK/core"

swiftc -emit-module -module-name UniformTypeIdentifiers -parse-as-library "$HERE/UniformTypeIdentifiers.swift" -o "$WORK/mods/UniformTypeIdentifiers.swiftmodule"
swiftc -emit-module -module-name AppKit -parse-as-library -I "$WORK/mods" "$HERE/AppKit.swift" -o "$WORK/mods/AppKit.swiftmodule"
swiftc -emit-module -module-name KtavCore -parse-as-library "$ROOT"/Sources/KtavCore/*.swift -o "$WORK/mods/KtavCore.swiftmodule"

cp "$ROOT"/Sources/Ktav/*.swift "$ROOT"/Sources/Ktav/Panels/*.swift "$WORK/app/"
# No Objective-C runtime on Linux: drop @objc and turn #selector(X) into a typed reference to X.
python3 - "$WORK/app" <<'PY'
import re, glob, sys
for f in glob.glob(sys.argv[1] + '/*.swift'):
    s = open(f, encoding='utf-8').read()
    s = re.sub(r'@objc\([A-Za-z]+\)\s*', '', s)
    s = s.replace('@objc ', '').replace('#selector(', 'Selector(_ref: ')
    open(f, 'w', encoding='utf-8').write(s)
PY
swiftc -typecheck -module-name Ktav -I "$WORK/mods" "$WORK"/app/*.swift && echo "✓ AppKit sources type-check against the stubs"
