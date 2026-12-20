#!/bin/bash
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
sourceDir="$SRCROOT/Tools/PluginHost"
buildDir="$PROJECT_TEMP_DIR/PluginHost"
target="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/WolmixPluginHost"
# JUCE 7 still references CGWindowListCreateImage, unavailable for deployment targets >= 15.
cmake -S "$sourceDir" -B "$buildDir" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DCMAKE_OSX_ARCHITECTURES="${ARCHS// /;}"
cmake --build "$buildDir" --parallel 6
install -m 755 "$buildDir/WolmixPluginHost" "$target"
codesign --force --options runtime --entitlements "$sourceDir/Host.entitlements" \
    --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$target"
