#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "NøiseCore debe compilarse en macOS con Xcode." >&2; exit 1
fi
swift build -c release --arch arm64
bin="$(swift build -c release --arch arm64 --show-bin-path)"
out="$(pwd)/dist"
app="$out/Nøise.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/NoiseMac" "$app/Contents/MacOS/NoiseMac"
lipo -verify_arch arm64 "$app/Contents/MacOS/NoiseMac"
cp Assets/Info.plist "$app/Contents/Info.plist"
iconset="$(mktemp -d)/Noise.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$iconset")"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" "$out/NoiseCore-macOS.zip"
echo "Aplicación: $app"
