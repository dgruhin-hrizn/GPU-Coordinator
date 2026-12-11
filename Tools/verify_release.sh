#!/bin/bash
# Inspect downloads against the matching checkout without running the apps.
set -euo pipefail
downloads=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
prefix="GPU-Coordinator-$version"
# Public fingerprint of the Developer ID Application leaf, not a secret.
identity=2FFD5095676CB42C7F3F703FF0FF5999B2857486
stage=$(mktemp -d)
trap 'rm -r -- "$stage"' EXIT
(cd "$downloads" && shasum -a 256 -c -) <Docs/SignedDownloads.sha256
for variant in standard boost; do
    name="$prefix-macOS-arm64.zip"
    flags=(--developer-id "$identity" --notarized)
    if [[ "$variant" == boost ]]; then
        name="$prefix-Fan-Boost-macOS-arm64.zip"
        flags+=(--with-fan-boost)
    fi
    ditto -x -k "$downloads/$name" "$stage/$variant"
    python3 Tools/check_bundle.py "${flags[@]}" "$stage/$variant/GPU Coordinator.app"
done
