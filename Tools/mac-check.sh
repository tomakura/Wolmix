#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "Requires macOS with Xcode"; exit 1; }
xcodebuild -version
bash Tools/check.sh
args=(-project Wolmix.xcodeproj -scheme Wolmix -destination 'platform=macOS' -derivedDataPath "$PWD/build/DerivedData" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual)
xcodebuild test "${args[@]}" -configuration Debug -only-testing:WolmixTests
xcodebuild build "${args[@]}" -configuration Release
app=build/DerivedData/Build/Products/Release/Wolmix.app
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" build/Wolmix-local.zip
shasum -a 256 build/Wolmix-local.zip
