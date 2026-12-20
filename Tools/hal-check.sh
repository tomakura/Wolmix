#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export TEST_RUNNER_WOLMIX_HAL_CHECK=1
export TEST_RUNNER_WOLMIX_HAL_SECONDS="${1:-2}"
xcodebuild test -project Wolmix.xcodeproj -scheme Wolmix -destination 'platform=macOS' \
    -derivedDataPath "$PWD/build/DerivedData" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual \
    -configuration Debug -only-testing:WolmixTests/HardwareOutputTests
