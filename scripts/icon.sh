#!/bin/sh
# Draws App/Jarvis.icns. Only needed after the design has changed.
set -e
cd "$(dirname "$0")/.."
work=.build/icon
mkdir -p "$work/Jarvis.iconset"
swiftc -swift-version 5 -enable-bare-slash-regex -o "$work/icon" scripts/icon/main.swift Sources/JarvisCore/*.swift
"$work/icon" "$work/icon.png"
for size in 16 32 128 256 512; do
    sips -z $size $size "$work/icon.png" --out "$work/Jarvis.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$work/icon.png" --out "$work/Jarvis.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns -o App/Jarvis.icns "$work/Jarvis.iconset"
