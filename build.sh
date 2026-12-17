#!/bin/bash
# Build FireVol.app into ./build (ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/FireVol.app/Contents/MacOS
swiftc -O -o build/FireVol.app/Contents/MacOS/FireVol main.swift
cp Info.plist build/FireVol.app/Contents/Info.plist
# app icon from assets/icon.png
ICONSET=build/FireVol.iconset; rm -rf "$ICONSET"; mkdir -p "$ICONSET" build/FireVol.app/Contents/Resources
for s in 16 32 128 256 512; do
  sips -z $s $s assets/icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) assets/icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o build/FireVol.app/Contents/Resources/FireVol.icns
codesign --force --sign - build/FireVol.app
echo "built build/FireVol.app"
