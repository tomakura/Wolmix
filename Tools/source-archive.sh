#!/bin/bash
# Package the exact committed application and runtime dependency sources after mac-check.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "$(git status --porcelain)" ]]; then
    echo 'Commit or set aside all changes before packaging corresponding source.' >&2
    exit 1
fi
revision=$(git rev-parse HEAD)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
name="Wolmix-source-${revision:0:12}"
src="$tmp/$name"
mkdir -p "$src/Dependencies" build
git archive "$revision" | tar -xf - -C "$src"
printf '%s\n' "$revision" > "$src/REVISION"
resolved=Wolmix.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
for package in FluidMenuBarExtra KeyboardShortcuts; do
    checkout="build/DerivedData/SourcePackages/checkouts/$package"
    pin=$(python3 - "$resolved" "$package" <<'PY'
import json,sys
pins=json.load(open(sys.argv[1]))["pins"]
print(next(p["state"]["revision"] for p in pins if p["identity"] == sys.argv[2].lower()))
PY
)
    [[ $(git -C "$checkout" rev-parse HEAD) == "$pin" ]] || { echo "$package revision mismatch" >&2; exit 1; }
    git -C "$checkout" archive --prefix="$package/" "$pin" | tar -xf - -C "$src/Dependencies"
done
juce=build/DerivedData/Build/Intermediates.noindex/Wolmix.build/PluginHost/_deps/juce-subbuild/juce-populate-prefix/src/archive.tar
expected=$(sed -n 's/.*SHA256=\([0-9a-f]*\).*/\1/p' Tools/PluginHost/CMakeLists.txt)
[[ $(shasum -a 256 "$juce" | cut -d' ' -f1) == "$expected" ]] || { echo 'JUCE source checksum mismatch' >&2; exit 1; }
tar -xf "$juce" -C "$src/Dependencies"
COPYFILE_DISABLE=1 tar -czf "build/$name.tar.gz" -C "$tmp" "$name"
shasum -a 256 "build/$name.tar.gz"
