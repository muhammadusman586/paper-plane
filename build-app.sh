#!/bin/sh
set -eu
export LC_ALL=C
cd "$(dirname "$0")"

case "${1:-}" in
  '' | --run) ;;
  *) echo 'Use ./build-app.sh or ./build-app.sh --run' >&2; exit 2 ;;
esac

relay="${PAPER_RELAY_URL:-}"
refuse() {
  echo 'PAPER_RELAY_URL must look like https://relay.example.com' >&2
  echo 'Use lowercase, with no path or slash at the end. A port such as :8443 is fine.' >&2
  exit 2
}
if [ -n "$relay" ]; then
  case "$relay" in *[!a-z0-9.:/-]*) refuse ;; esac
  label='[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?'
  printf '%s\n' "$relay" | grep -Eq "^https://($label\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])(:[1-9][0-9]{1,4})?$" || refuse
  [ "${#relay}" -le 267 ] || refuse
fi

swift build -c release --arch arm64 --arch x86_64 --product PaperPlane
bin=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)
app="$PWD/dist/Paper Plane.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/PaperPlane" "$app/Contents/MacOS/PaperPlane"
strip -S -x "$app/Contents/MacOS/PaperPlane"
for arch in arm64 x86_64; do
  lipo -archs "$app/Contents/MacOS/PaperPlane" | grep -qw "$arch" || { echo "Missing $arch" >&2; exit 1; }
done
cp scripts/PaperPlane.icns "$app/Contents/Resources/PaperPlane.icns"
cp scripts/Info.plist "$app/Contents/Info.plist"
if [ -n "$relay" ]; then
  plutil -insert PaperRelayURL -string "$relay" "$app/Contents/Info.plist"
fi
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
if [ -n "$relay" ]; then kind='' label=''; else kind=practice label=' practice'; fi
zip="$PWD/dist/Paper-Plane-$version${kind:+-$kind}.zip"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
folder="$work/Paper Plane $version$label"
mkdir "$folder"
ditto --norsrc "$app" "$folder/Paper Plane.app"
scripts/make-guide.sh $kind > "$folder/Install Guide.html"
rm -f "$zip"
ditto -c -k --norsrc --keepParent "$folder" "$zip"

echo "Built $app"
echo "Built $zip"
if [ -n "$relay" ]; then
  echo "This copy uses $relay"
else
  echo 'Practice only. It cannot reach a friend. Set PAPER_RELAY_URL to build one that can.'
fi
if [ "${1:-}" = --run ]; then
  open "$app"
fi
