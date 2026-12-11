#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=build
case "$*" in
    "") ;;
    --with-fan-boost) out=build/boost ;;
    *) echo 'Usage: ./build.sh [--with-fan-boost]' >&2; exit 2 ;;
esac
mkdir -p "$out"
# Start from an empty bundle. Never carry a helper or stale resource into a release.
stage=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -r -- "$stage"' EXIT
app="$stage/GPU Coordinator.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Adapters"
cp Info.plist "$app/Contents/Info.plist"
mkdir -p "$stage/AppIcon.iconset"
swift Tools/Icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp LICENSE Guide.txt PRIVACY.md SECURITY.md Registry/engines.json "$app/Contents/Resources/"
cp Adapters/{gpucoord,relay,lms_watch,mlx_stream}.py "$app/Contents/Resources/Adapters/"
flags=(-swift-version 5 -O -target arm64-apple-macosx14.0)
if [[ "$out" == build/boost ]]; then
    helper="$app/Contents/MacOS/GPUFanBoost"
    swiftc "${flags[@]}" -D FAN_HELPER Sources/{Sensors,FanControl}.swift Helper/*.swift -o "$helper"
    codesign --force --sign - --identifier local.gpucoordinator.boost "$helper"
    digest="$(shasum -a 256 "$helper" | cut -d ' ' -f 1)"
    printf 'let helperDigest = "%s"\n' "$digest" > "$stage/HelperDigest.swift"
    flags+=(-D ENABLE_FAN_BOOST "$stage/HelperDigest.swift")
fi
swiftc "${flags[@]}" Sources/*.swift -o "$app/Contents/MacOS/GPUCoordinator"
codesign --force --sign - --identifier local.gpucoordinator.app "$app"
codesign --verify --deep --strict "$app"
dest="$out/GPU Coordinator.app"
if [[ -e "$dest" || -L "$dest" ]]; then mv "$dest" "$stage/previous.app"; fi
mv "$app" "$dest"
