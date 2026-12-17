#!/bin/sh
# Builds everything and prints only errors and warnings. Extra arguments go to `swift build`.
cd "$(dirname "$0")/.." || exit 1
log=$(mktemp)
swift build "$@" >"$log" 2>&1
status=$?
sed -e 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "^/.*(error|warning):|^error:" | sed -E 's/ \[#.*//' | sort -u | cut -c1-300 | head -60
rm -f "$log"
exit $status
