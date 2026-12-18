#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release -Xswiftc -gnone
python3 tools/package.py "$(swift build -c release --show-bin-path)/nokey"
codesign --force --sign - --options runtime --timestamp=none dist/nokey.app
codesign --verify --strict dist/nokey.app
printf '%s\n' "Open dist/nokey.app for the local vault or dist/nokey.html for the offline demo."
