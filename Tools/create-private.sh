#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
repo=tomakura/Wolmix
[[ "$(gh api --hostname github.com user --jq .login)" == tomakura ]] || { echo "Expected tomakura on github.com"; exit 1; }
export GH_HOST=github.com
[[ -d .git ]] || git init -b main
[[ -z "$(git remote)" ]] || { echo "Found existing remote. Inspect it before continuing."; exit 1; }
[[ "$(git branch --show-current)" == main ]]
git add -- README.md LICENSE .github .gitignore .gitattributes Wolmix WolmixTests Wolmix.xcodeproj Docs Tools
git diff --cached --stat
if ! git diff --cached --quiet; then git commit -m "Start Wolmix with output profiles and manual EQ"; fi
gh repo create "$repo" --private --description 'Wolmix macOS audio mixer based on FineTune'
[[ "$(gh repo view "$repo" --json visibility --jq .visibility)" == PRIVATE ]]
git remote add origin "https://github.com/$repo.git"
git -c credential.https://github.com.helper='!gh auth git-credential' push -u origin main
gh repo view "$repo" --json url,visibility
