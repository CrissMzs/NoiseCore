#!/usr/bin/env bash
# Xcode embeds only the TDLib framework previously built locally for this SDK.
set -euo pipefail
src="$SRCROOT/Vendor/ios-tdlib/$PLATFORM_NAME/NoiseTDLib.framework"
dst="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/NoiseTDLib.framework"
if [[ ! -f "$src/NoiseTDLib" ]]; then
    rm -rf "$dst"
    echo "warning: TDLib opcional de iOS sin preparar. Consulta Apps/NoiseiOS/README.md para vincular Telegram."
    exit 0
fi
mkdir -p "$(dirname "$dst")"
rm -rf "$dst"
ditto "$src" "$dst"
if [[ "${CODE_SIGNING_ALLOWED:-NO}" == YES ]]; then
    /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$dst"
fi
