#!/usr/bin/env bash
set -euo pipefail

# Keep this build isolated from the macOS workspace and Xcode's previous modules.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="$ROOT/DerivedData/iOS-arm64"
APP="$DERIVED/Build/Products/Debug-iphonesimulator/NoiseiOS.app"
MODE="${1:-}"
if [[ -n "$MODE" && "$MODE" != "--run" ]]; then
  echo "Usage: bash scripts/build-ios-simulator.sh [--run]" >&2
  exit 2
fi

xcodebuild -workspace "$ROOT/NoiseCore.xcworkspace" \
  -scheme NoiseiOS -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DERIVED" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO SWIFT_ENABLE_EXPLICIT_MODULES=NO \
  _EXPERIMENTAL_SWIFT_EXPLICIT_MODULES=NO CODE_SIGNING_ALLOWED=NO build

# Check the app and the shared Swift module are both available for Apple silicon.
xcrun lipo "$APP/NoiseiOS" -verify_arch arm64
test -f "$DERIVED/Build/Products/Debug-iphonesimulator/NoiseCore.swiftmodule/arm64-apple-ios-simulator.swiftmodule"
echo "ARM64 simulator build: $APP"

if [[ "$MODE" == "--run" ]]; then
  if ! xcrun simctl list devices booted | grep -q '(Booted)'; then
    echo "Open Simulator, boot an iPhone, then rerun with --run." >&2
    exit 1
  fi
  xcrun simctl install booted "$APP"
  xcrun simctl launch booted com.crissmzs.noisecore.ios
fi
