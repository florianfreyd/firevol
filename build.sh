#!/bin/bash
# Build FireVol.app into ./build (ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/FireVol.app/Contents/MacOS
swiftc -O -o build/FireVol.app/Contents/MacOS/FireVol main.swift
cp Info.plist build/FireVol.app/Contents/Info.plist
codesign --force --sign - build/FireVol.app
echo "built build/FireVol.app"
