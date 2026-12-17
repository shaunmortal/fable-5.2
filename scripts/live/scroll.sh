#!/bin/sh
# Says "scroll down" to a long test page in a new Chrome window, with the pointer on the page, the tab strip, the address bar and outside.
# Then the same in full screen. Each must move the page 480 px. Moves the pointer and the screen for about 12 seconds.
cd "$(dirname "$0")/../.." || exit 1
out=.build/out/Products/Debug
swift build --target JarvisMac >/dev/null || exit 1
swiftc -swift-version 6 -I "$out" scripts/live/scroll.swift "$out/JarvisMac.o" "$out/JarvisCore.o" -framework Carbon -framework CoreAudio -o .build/live-scroll || exit 1
python3 -I -c "
rows = ''.join(f'<p style=\"height:60px;margin:0\">Row {i}</p>' for i in range(400))
open('.build/scroll.html', 'w').write('<!doctype html><title>y=0</title>' + rows + '<script>addEventListener(\"scroll\", () => document.title = \"y=\" + Math.round(scrollY))</script>')"
open -na "Google Chrome" --args --new-window "file://$PWD/.build/scroll.html" && sleep 2.5
.build/live-scroll; status=$?
osascript -e 'tell application "Google Chrome" to close (every window whose title starts with "y=")'
exit $status
