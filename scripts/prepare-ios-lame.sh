#!/usr/bin/env bash
# Build the upstream LGPL LAME encoder as an embedded iOS framework.
# Run explicitly once on a Mac; ordinary Xcode builds never fetch dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "LAME para iOS requiere Xcode en macOS." >&2; exit 1
fi
root="$PWD"
out="$root/Apps/NoiseiOS/Vendor/ios-lame"
cache="${NOISE_LAME_CACHE:-$HOME/Library/Caches/NoiseCore/lame}"
mkdir -p "$cache" "$(dirname "$out")"
archive="$cache/lame-3.100.tar.gz"
expected=ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
valid() { [[ -f "$1" ]] && [[ "$(shasum -a 256 "$1" | awk '{print $1}')" == "$expected" ]]; }
if ! valid "$archive"; then
  tmp="$archive.part"
  rm -f "$tmp"
  curl --fail --location --retry 3 --connect-timeout 20 --max-time 240 \
    'https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz' -o "$tmp"
  if ! valid "$tmp"; then rm -f "$tmp"; echo "SHA-256 de LAME incorrecto." >&2; exit 1; fi
  mv "$tmp" "$archive"
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/noise-lame.XXXXXX")"
trap 'rm -rf "$work"' EXIT
tar -xzf "$archive" -C "$work"
src="$work/lame-3.100"
dest="$work/vendor"
mkdir -p "$dest"
build_framework() {
  local sdk="$1" platform="$2" target="$3" dir="$work/build-$1"
  local sdkroot clang framework lib
  sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  clang="$(xcrun --sdk "$sdk" --find clang)"
  mkdir -p "$dir"
  (
    cd "$dir"
    # Disable the LAME CLI, MP3 decoder and x86 assembly: encoding only.
    export CC="$clang -target $target -isysroot $sdkroot"
    export CFLAGS="-O2 -fPIC"
    export LDFLAGS="-target $target -isysroot $sdkroot"
    export AR="$(xcrun --sdk "$sdk" --find ar)"
    export RANLIB="$(xcrun --sdk "$sdk" --find ranlib)"
    "$src/configure" --host=arm-apple-darwin --build="$("$src/config.guess")" \
      --disable-frontend --disable-decoder --disable-gtktest --disable-nasm \
      --enable-static --disable-shared --with-pic
    make -j "$(sysctl -n hw.logicalcpu)" -C libmp3lame
  )
  lib="$dir/libmp3lame/.libs/libmp3lame.a"
  test -f "$lib"
  framework="$dest/$sdk/NoiseLAME.framework"
  mkdir -p "$framework"
  "$clang" -target "$target" -isysroot "$sdkroot" -dynamiclib \
    "-Wl,-force_load,$lib" -Wl,-install_name,@rpath/NoiseLAME.framework/NoiseLAME \
    -Wl,-compatibility_version,3.0 -Wl,-current_version,3.100 -lm -o "$framework/NoiseLAME"
  xcrun lipo "$framework/NoiseLAME" -verify_arch arm64
  xcrun nm -gU "$framework/NoiseLAME" > "$dir/exports.txt"
  grep -q ' _lame_init$' "$dir/exports.txt"
  cat > "$framework/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.crissmzs.noisecore.lame</string>
<key>CFBundleName</key><string>NoiseLAME</string>
<key>CFBundleExecutable</key><string>NoiseLAME</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>3100</string>
<key>CFBundleShortVersionString</key><string>3.100</string>
<key>MinimumOSVersion</key><string>17.0</string>
<key>CFBundleSupportedPlatforms</key><array><string>$platform</string></array>
</dict></plist>
PLIST
  cp "$src/COPYING" "$framework/LAME-LICENSE.txt"
  printf '%s\n' 'LAME 3.100 · LGPL' 'Source: https://sourceforge.net/projects/lame/files/lame/3.100/' "SHA-256: $expected" > "$framework/LAME-SOURCE.txt"
}
build_framework iphoneos iPhoneOS arm64-apple-ios17.0
build_framework iphonesimulator iPhoneSimulator arm64-apple-ios17.0-simulator
mkdir -p "$out"
for sdk in iphoneos iphonesimulator; do
  rm -rf "$out/$sdk"
  mv "$dest/$sdk" "$out/$sdk"
done
echo "LAME listo. Xcode incorporará el framework de la plataforma y lo firmará."
