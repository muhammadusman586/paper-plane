#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build -c release --product PaperPlane
bin=$(swift build -c release --show-bin-path)
app="$PWD/.build/Paper Plane.app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/PaperPlane" "$app/Contents/MacOS/PaperPlane"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>PaperPlane</string>
  <key>CFBundleIdentifier</key><string>com.muhammadusman586.PaperPlane</string>
  <key>CFBundleName</key><string>Paper Plane</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [ "${1:-}" = --run ]; then
  open "$app"
fi
