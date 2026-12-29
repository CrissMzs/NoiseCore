#!/usr/bin/env bash
# Xcode run-script phase: use only the framework explicitly built from source.
set -euo pipefail
src="$SRCROOT/Vendor/ios-lame/$PLATFORM_NAME/NoiseLAME.framework"
dst="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/NoiseLAME.framework"
if [[ ! -f "$src/NoiseLAME" ]]; then
  rm -rf "$dst"
  echo "warning: Codificador LAME opcional de iOS sin preparar. Solo se podrán subir MP3 compatibles; ejecuta scripts/prepare-ios-lame.sh."
  exit 0
fi
mkdir -p "$(dirname "$dst")"
rm -rf "$dst"
ditto "$src" "$dst"
if [[ "${CODE_SIGNING_ALLOWED:-NO}" == YES ]]; then
  identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
  /usr/bin/codesign --force --sign "$identity" --timestamp=none "$dst"
fi
