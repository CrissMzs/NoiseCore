#!/usr/bin/env bash
# Wrap local, official TDLib iOS dylibs as platform-specific app frameworks.
# Run TDLib's documented example/ios build first. No downloaded binaries.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "Se requiere macOS y Xcode." >&2; exit 1; }
[[ $# == 1 ]] || { echo "Uso: $0 /ruta/td/example/ios/tdjson" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
source_dir="$(cd "$1" && pwd)"
dest="$root/Apps/NoiseiOS/Vendor/ios-tdlib"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
for mapping in 'iphoneos:iOS:IOS' 'iphonesimulator:iOS-simulator:IOSSIMULATOR'; do
    IFS=: read -r sdk folder platform <<<"$mapping"
    input="$source_dir/$folder/lib/libtdjson.dylib"
    [[ -f "$input" ]] || { echo "Falta $input; compila TDLib desde su código fuente oficial." >&2; exit 1; }
    fw="$tmp/$sdk/NoiseTDLib.framework"
    mkdir -p "$fw"
    # Nøise uses arm64 on both iPhone and Apple Silicon simulator.
    xcrun lipo "$input" -thin arm64 -output "$fw/NoiseTDLib" 2>/dev/null || {
        [[ "$(xcrun lipo -archs "$input")" == arm64 ]] || exit 1
        cp "$input" "$fw/NoiseTDLib"
    }
    xcrun vtool -show-build "$fw/NoiseTDLib" | grep -Eq "platform[[:space:]]+$platform([[:space:]]|$)" || {
        echo "El binario no corresponde a $sdk." >&2; exit 1;
    }
    symbols="$(xcrun nm -gU "$fw/NoiseTDLib")"
    for symbol in td_create_client_id td_send td_receive td_execute; do
        grep -Eq "[[:space:]]_${symbol}$" <<<"$symbols" || { echo "Falta $symbol" >&2; exit 1; }
    done
    /usr/bin/codesign --remove-signature "$fw/NoiseTDLib" 2>/dev/null || true
    xcrun install_name_tool -id '@rpath/NoiseTDLib.framework/NoiseTDLib' "$fw/NoiseTDLib"
    # Only system dependencies are supported: OpenSSL must be compiled in.
    deps="$(xcrun otool -L "$fw/NoiseTDLib" | tail -n +2 | awk '{print $1}')"
    while IFS= read -r dep; do
        case "$dep" in @rpath/NoiseTDLib.framework/NoiseTDLib|/usr/lib/*|/System/Library/*) ;; *) echo "Dependencia no incorporada: $dep" >&2; exit 1;; esac
    done <<<"$deps"
    cat >"$fw/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>NoiseTDLib</string>
<key>CFBundleIdentifier</key><string>com.crissmzs.noisecore.tdlib</string>
<key>CFBundleName</key><string>NoiseTDLib</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>17.0</string>
</dict></plist>
PLIST
done
mkdir -p "$dest"
for sdk in iphoneos iphonesimulator; do
    rm -rf "$dest/$sdk/NoiseTDLib.framework"
    mkdir -p "$dest/$sdk"
    ditto "$tmp/$sdk/NoiseTDLib.framework" "$dest/$sdk/NoiseTDLib.framework"
done
echo "TDLib preparado para iPhone y simulador ARM64. Abre NoiseCore.xcworkspace y compila NoiseiOS."
