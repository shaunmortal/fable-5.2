#!/bin/zsh
# Live test of how fast a learned command is. Claude cannot see a page it opened behind the backdrop, so here it would never finish
# and keep the habit (it tried again in Safari on 2026-12-16); the test therefore writes the habit Claude made in that run, one `open`,
# and speaks its words. Jarvis is pointed at a port where nothing listens: if the words are not matched, nothing reaches Claude and
# nothing is opened. Free. It opens the YouTube home page once in the default browser, behind a backdrop that hides the screen. It
# waits until nobody has touched the Mac for 50 s, gives the front back and moves the habits file it wrote into the test folder.
here=${0:A:h}; root=${here:h:h}; bin=$root/.build/out/Products/Debug
live=${JARVIS_LIVE_OUT:-$root/.build/live}; out=$live/habit; mkdir -p $out
tap=$live/tap; listen=15
habits="$HOME/Library/Application Support/Jarvis/habits.json"
[ -e "$habits" ] && { echo "STOPPED: there is a habits file already, and the test would mix with it"; exit 1; }
[ -x $tap -a $tap -nt $here/tap.swift ] || swiftc -O $here/tap.swift -o $tap || exit 1
[ -f $out/voice.wav ] || python3 -I $here/voice.py "Show me the YouTube home page." $out/voice.wav > $out/voice.end || exit 1
idle() { ioreg -c IOHIDSystem -r -d 1 | awk '/HIDIdleTime/ {printf "%.0f", $NF/1e9; exit}'; }

one() {
  local log=$out/run$1 j started
  rm -rf $log; mkdir -p $log; : > $log/proxy.log
  started=$(date '+%Y-%m-%d %H:%M:%S')
  JARVIS_BASE_URL=http://127.0.0.1:9 $bin/Jarvis -hear $out/voice.wav > $log/app.log 2>&1 & j=$!
  sleep $listen
  kill $j
  /usr/bin/log show --start "$started" --info --predicate 'subsystem == "Jarvis"' --style compact 2>/dev/null > $log/jarvis.log
}

for i in {1..120}; do [ "$(idle)" -ge 50 ] && break; sleep 5; done
[ "$(idle)" -ge 50 ] || { echo "STOPPED: somebody is using the Mac"; exit 1; }
before=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier')
$bin/Fixture --backdrop > $out/backdrop.log 2>&1 & bd=$!
for i in {1..25}; do [ "$($tap backdrop)" = 1 ] && break; sleep 0.2; done; sleep 0.5
[ "$($tap backdrop)" = 1 ] || { echo "STOPPED: no backdrop"; kill $bd; exit 1; }
# What Claude did for these words, under the ways the recognizer may write them.
( umask 077; mkdir -p "${habits:h}"; python3 -I -c '
import json, sys
open_youtube = [{"name": "open", "input": {"target": "https://www.youtube.com", "place": "maximize"}}]
words = ["show me the youtube home page", "show me the youtube homepage"]
json.dump([{"words": w, "uses": open_youtube} for w in words], open(sys.argv[1], "w"))' "$habits" )
one 2
kill $bd; $tap front $before
mv "$habits" $out/habits.json

python3 -I - $out <<'EOF'
import datetime, json, os, re, sys
out = sys.argv[1]; end_after = float(open(f'{out}/voice.end').read())
for n in (1, 2):
    log = f'{out}/run{n}'
    if not os.path.isdir(log): continue
    text = open(f'{log}/jarvis.log').read()
    start = re.search(r'(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+) .*The recording starts', text)
    if not start: print(f'== run {n}: no recording found'); continue
    if n == 2 and 'took' not in text: print('== run 2: the words were not matched, nothing was done')
    end = datetime.datetime.strptime(start.group(1), '%Y-%m-%d %H:%M:%S.%f').timestamp() + end_after
    print(f'== run {n}')
    for stamp, line in re.findall(r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+) .*?(A (?:learned|quick) command took \d+ ms)', text, re.M):
        print(f'  {datetime.datetime.strptime(stamp, "%Y-%m-%d %H:%M:%S.%f").timestamp() - end:+.2f} s after the voice stopped: {line}')
    for row in open(f'{log}/proxy.log'):
        r = json.loads(row); u = r.get('usage', {})
        print(f"  request {r['at'] - end:+.2f} s, {r['status']} {r.get('model')}, answer starts {r.get('headers_after')} s, first tool "
              f"{r.get('first_tool')} s, done {r.get('total')} s, {r.get('blocks')} in={u.get('input_tokens')} out={u.get('output_tokens')}")
EOF
