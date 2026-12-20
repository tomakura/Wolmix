#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 Wolmix/Plugins/PluginSlot.swift Wolmix/Models/{EQSettings,AutoEQProfile,MixBook}.swift Tools/main.swift -o "$tmp/check"
"$tmp/check"
find Wolmix WolmixTests -name '*.swift' -print0 | xargs -0 swiftc -frontend -parse
