#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc Sources/PaperPlane/Paper.swift scripts/icon/main.swift -o "$work/icon"
"$work/icon" "$work/PaperPlane.iconset"
iconutil -c icns "$work/PaperPlane.iconset" -o scripts/PaperPlane.icns
if [ -n "${1:-}" ]; then
  mkdir -p "$1"
  cp "$work/PaperPlane.iconset/"*.png "$1"
fi
echo "Made $PWD/scripts/PaperPlane.icns"
