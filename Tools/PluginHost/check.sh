#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "${1:?Specify the built Wolmix.app path}/Contents/MacOS/WolmixPluginHost" "$tmp/"
shift
swiftc -swift-version 6 -DPLUGIN_HOST_TESTS Wolmix/Plugins/{PluginSlot,PluginHost,PluginChain}.swift \
    Tools/PluginHost/Tests/main.swift -o "$tmp/check"
"$tmp/check" "$@"
