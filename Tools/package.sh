#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$1" == "v$version" ]]
test -z "$(git status --porcelain)"
./build.sh
python3 Tools/check_bundle.py
prefix="GPU-Coordinator-$version"
out="$PWD/build/release"
mkdir "$out"
git archive --format=zip --prefix="$prefix/" -o "$out/$prefix-source.zip" HEAD
ditto -c -k --norsrc --noextattr --noqtn --keepParent "build/GPU Coordinator.app" "$out/$prefix-macOS-arm64.zip"
(cd "$out" && shasum -a 256 "$prefix-macOS-arm64.zip" "$prefix-source.zip" > "$prefix-SHA256SUMS.txt")
