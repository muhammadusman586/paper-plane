#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc Sources/PaperPlane/Paper.swift scripts/icon/main.swift -o "$work/icon"
"$work/icon" "$work/PaperPlane.iconset" docs/icon
iconutil -c icns "$work/PaperPlane.iconset" -o scripts/PaperPlane.icns
echo "Made $PWD/scripts/PaperPlane.icns and docs/icon"
