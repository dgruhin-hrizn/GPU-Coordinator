#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/GPU Coordinator.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
mkdir -p build/AppIcon.iconset
swift Tools/Icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp LICENSE Guide.txt Registry/engines.json "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/Adapters"
cp Adapters/{gpucoord,relay,lms_watch,mlx_stream}.py "$app/Contents/Resources/Adapters/"
swiftc -swift-version 5 -O -target arm64-apple-macosx14.0 Sources/*.swift -o "$app/Contents/MacOS/GPUCoordinator"
codesign --force --sign - --identifier local.gpucoordinator.app "$app"
codesign --verify --strict "$app"
