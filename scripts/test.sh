#!/bin/sh
# Runs the tests and prints only what matters. Extra arguments go to `swift test`.
cd "$(dirname "$0")/.." || exit 1
# With only the Command Line Tools installed, the compiler does not always find the test macros by itself.
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
[ -d "$plugins" ] && set -- -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"
log=$(mktemp)
swift test "$@" >"$log" 2>&1
status=$?
sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "error:|✘|Test run with" | sort -u | cut -c1-400 | head -40
rm -f "$log"
exit $status
