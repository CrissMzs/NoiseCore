#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "NøiseCore debe compilarse en macOS con Xcode." >&2; exit 1
fi
ort="$(bash scripts/prepare-ort.sh)"
swift build -c release --arch arm64 -Xcc -DNOISE_BUNDLED_ORT -Xcc "-I$ort/include"
bin="$(swift build -c release --arch arm64 --show-bin-path)"
out="$(pwd)/dist"
app="$out/Nøise.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
mkdir -p "$app/Contents/Frameworks"
runtime="$app/Contents/Frameworks/libonnxruntime.dylib"
cp -L "$ort/lib/libonnxruntime.dylib" "$runtime"
cp "$ort/LICENSE" "$app/Contents/Resources/ONNXRuntime-LICENSE"
if [[ -f "$ort/ThirdPartyNotices.txt" ]]; then cp "$ort/ThirdPartyNotices.txt" "$app/Contents/Resources/ONNXRuntime-ThirdPartyNotices.txt"; fi
codesign --force --sign - "$runtime"
# Standard native MP3 encoder, distributed as a separate dynamic library.
if [[ ! -f "$(brew --prefix lame)/lib/libmp3lame.dylib" ]]; then brew install lame; fi
lame="$(brew --prefix lame)"
mp3lib="$app/Contents/Frameworks/libmp3lame.dylib"
cp -L "$lame/lib/libmp3lame.dylib" "$mp3lib"
codesign --force --sign - "$mp3lib"
lipo "$mp3lib" -verify_arch arm64
for notice in COPYING LICENSE LICENSE.txt; do if [[ -f "$lame/$notice" ]]; then cp "$lame/$notice" "$app/Contents/Resources/LAME-$notice"; fi; done
printf "%s\n" "LAME MP3 encoder, LGPL 2.0 or later. Source: https://lame.sourceforge.io/" > "$app/Contents/Resources/LAME-source.txt"
python3 -c 'import sys,ctypes; assert ctypes.CDLL(sys.argv[1]).lame_init' "$mp3lib"
# TDLib is a native client, not a browser runtime. Relocate its bottle dependencies.
if [[ ! -f "$(brew --prefix tdlib)/lib/libtdjson.dylib" ]]; then brew install tdlib; fi
python3 scripts/bundle-tdlib.py "$(brew --prefix tdlib)/lib/libtdjson.dylib" "$app/Contents/Frameworks" "$app/Contents/Resources"
python3 -c 'import sys,ctypes; assert ctypes.CDLL(sys.argv[1]).td_create_client_id' "$app/Contents/Frameworks/libtdjson.dylib"
python3 -c 'import sys,ctypes; assert ctypes.CDLL(sys.argv[1]).OrtGetApiBase' "$runtime"
cp "$bin/NoiseMac" "$app/Contents/MacOS/NoiseMac"
lipo "$app/Contents/MacOS/NoiseMac" -verify_arch arm64
cp Assets/Info.plist "$app/Contents/Info.plist"
cp -R Assets/Localizations/*.lproj "$app/Contents/Resources/"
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
