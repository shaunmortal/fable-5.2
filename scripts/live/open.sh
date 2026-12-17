#!/bin/sh
# "Open the chrome" from another Space, such as a full-screen VS Code, while Chrome is in full screen in its own: Chrome must show.
# Switches the screen to Chrome and back, for about three seconds.
cd "$(dirname "$0")/../.." || exit 1
out=.build/out/Products/Debug
swift build --target JarvisMac >/dev/null || exit 1
swiftc -swift-version 6 -I "$out" scripts/live/open.swift "$out/JarvisMac.o" "$out/JarvisCore.o" -framework Carbon -framework CoreAudio -o .build/live-open || exit 1
exec .build/live-open
