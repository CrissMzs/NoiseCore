#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "NøiseCore debe compilarse en macOS con Xcode." >&2; exit 1
fi
# SwiftUI macros are provided by the full Xcode toolchain. A standalone
# Command Line Tools SDK can appear compatible but fail on @State macros.
developer="$(xcode-select --print-path 2>/dev/null || true)"
if [[ "$developer" == *.app ]]; then developer="$developer/Contents/Developer"; fi
if [[ -z "$developer" || "$developer" == */CommandLineTools || ! -x "$developer/usr/bin/xcodebuild" ]]; then
  if [[ -x /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild ]]; then
    developer=/Applications/Xcode.app/Contents/Developer
    echo "Usando Xcode completo en lugar de Command Line Tools." >&2
  else
    echo "Se necesita Xcode completo para SwiftUI. Abre Xcode > Settings > Locations y selecciona Xcode en Command Line Tools." >&2
    echo "Si Xcode está en Aplicaciones: sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer" >&2
    exit 1
  fi
fi
# Scope the choice to this build, without replacing the user's system setting.
export DEVELOPER_DIR="$developer"
echo "Xcode: $DEVELOPER_DIR" >&2
xcrun xcodebuild -version >&2
sdk="$(xcrun --sdk macosx --show-sdk-path)"
echo "SDK macOS: $sdk" >&2
# Resolve Apple Silicon Homebrew even when Xcode or the terminal has a
# minimal PATH. Do not compile or create a visible bundle without dependencies.
if [[ -x /opt/homebrew/bin/brew ]]; then
  brew_bin=/opt/homebrew/bin/brew
elif command -v brew >/dev/null 2>&1; then
  brew_bin="$(command -v brew)"
else
  echo "Falta Homebrew. Instálalo desde https://brew.sh y vuelve a ejecutar este script." >&2
  exit 1
fi
export PATH="$(dirname "$brew_bin"):$PATH"
ensure_formula() {
  local formula="$1" library="$2" prefix
  prefix="$("$brew_bin" --prefix "$formula" 2>/dev/null)" || prefix=""
  if [[ -z "$prefix" || ! -f "$prefix/lib/$library" ]]; then
    echo "Instalando dependencia: $formula" >&2
    "$brew_bin" install "$formula" >&2 || return 1
    prefix="$("$brew_bin" --prefix "$formula")" || return 1
  fi
  if [[ ! -f "$prefix/lib/$library" ]]; then
    echo "No se encontró $library. Comprueba la instalación de $formula." >&2
    return 1
  fi
  lipo "$prefix/lib/$library" -verify_arch arm64 >&2 || return 1
  printf '%s\n' "$prefix"
}
lame="$(ensure_formula lame libmp3lame.dylib)"
tdlib="$(ensure_formula tdlib libtdjson.dylib)"
ort="$(bash scripts/prepare-ort.sh)"
xcrun swift build -c release --arch arm64 -Xcc -DNOISE_BUNDLED_ORT -Xcc "-I$ort/include"
bin="$(xcrun swift build -c release --arch arm64 --show-bin-path)"
out="$(pwd)/dist"
# Build in a private staging directory. Publish the .app only after the
# executable, Info.plist, icon, libraries and signature have been verified.
mkdir -p "$out"
stage="$(mktemp -d "$out/.noise-build.XXXXXX")"
final="$out/Nøise.app"
previous="$stage/previous.app"
app="$stage/Nøise.app"
cleanup() {
  if [[ -e "$previous" && ! -e "$final" ]]; then
    mv "$previous" "$final"
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
mkdir -p "$app/Contents/Frameworks"
runtime="$app/Contents/Frameworks/libonnxruntime.dylib"
cp -L "$ort/lib/libonnxruntime.dylib" "$runtime"
cp "$ort/LICENSE" "$app/Contents/Resources/ONNXRuntime-LICENSE"
if [[ -f "$ort/ThirdPartyNotices.txt" ]]; then cp "$ort/ThirdPartyNotices.txt" "$app/Contents/Resources/ONNXRuntime-ThirdPartyNotices.txt"; fi
codesign --force --sign - "$runtime"
# Standard native MP3 encoder, distributed as a separate dynamic library.
mp3lib="$app/Contents/Frameworks/libmp3lame.dylib"
cp -L "$lame/lib/libmp3lame.dylib" "$mp3lib"
codesign --force --sign - "$mp3lib"
lipo "$mp3lib" -verify_arch arm64
for notice in COPYING LICENSE LICENSE.txt; do if [[ -f "$lame/$notice" ]]; then cp "$lame/$notice" "$app/Contents/Resources/LAME-$notice"; fi; done
printf "%s\n" "LAME MP3 encoder, LGPL 2.0 or later. Source: https://lame.sourceforge.io/" > "$app/Contents/Resources/LAME-source.txt"
python3 -c 'import sys,ctypes; assert ctypes.CDLL(sys.argv[1]).lame_init' "$mp3lib"
# TDLib is a native client, not a browser runtime. Relocate its bottle dependencies.
python3 scripts/bundle-tdlib.py "$tdlib/lib/libtdjson.dylib" "$app/Contents/Frameworks" "$app/Contents/Resources"
python3 -c 'import sys,ctypes; assert ctypes.CDLL(sys.argv[1]).td_create_client_id' "$app/Contents/Frameworks/libtdjson.dylib"
python3 -c 'import sys,ctypes; assert ctypes.CDLL(sys.argv[1]).OrtGetApiBase' "$runtime"
cp "$bin/NoiseMac" "$app/Contents/MacOS/NoiseMac"
lipo "$app/Contents/MacOS/NoiseMac" -verify_arch arm64
cp Assets/Info.plist "$app/Contents/Info.plist"
cp -R Assets/Localizations/*.lproj "$app/Contents/Resources/"
iconset="$stage/Noise.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$iconset"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
test -x "$app/Contents/MacOS/NoiseMac"
test -s "$app/Contents/Resources/AppIcon.icns"
ditto -c -k --keepParent "$app" "$stage/NoiseCore-macOS.zip"
# Preserve the last usable build when a dependency or packaging step fails.
if [[ -e "$final" ]]; then mv "$final" "$previous"; fi
mv "$app" "$final"
mv -f "$stage/NoiseCore-macOS.zip" "$out/NoiseCore-macOS.zip"
echo "Aplicación: $final"
