#!/bin/sh
# Times Jarvis's own Cerebras client for real, see express.swift. Usage: express.sh [rounds] [seconds between requests] [only cases with this word]
cd "$(dirname "$0")/../.." || exit 1
out=.build/out/Products/Debug
swift build --target JarvisCore >/dev/null || exit 1
for name in bench express; do
  cp "scripts/live/$name.swift" .build/main.swift
  swiftc -swift-version 6 -I "$out" .build/main.swift "$out/JarvisCore.o" -o ".build/live-$name" || exit 1
done
.build/live-bench .build/live.jpg </dev/null || exit 1
exec python3 -I -c "
import os, sys
sys.dont_write_bytecode = True; sys.path.insert(0, 'scripts/live')
from cerebras import saved_in
os.environ['CEREBRAS_API_KEY'] = os.environ.get('CEREBRAS_API_KEY') or saved_in('.env') or ''
os.execv('.build/live-express', ['express', '.build/live.jpg', *sys.argv[1:]])" "${1:-1}" "${2:-15}" "${3:-}"
