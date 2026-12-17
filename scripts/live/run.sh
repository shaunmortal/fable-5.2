#!/bin/zsh
# Live test against the real Claude API: one spoken request per model, on a test window in front of a backdrop that hides
# everything else on the screen. Each model costs a few cents, billed to the signed-in account: run it only with the owner's yes.
# It waits until nobody has touched the Mac for 50 s, and gives the front back afterwards.
# Usage: scripts/live/run.sh [model ...]   models: fastest standard quick light   (default: fastest)
# JARVIS_LIVE_DIRECT=1 talks to the API without the timing proxy, as the app does: only the test window's times are recorded.
here=${0:A:h}; root=${here:h:h}; bin=$root/.build/out/Products/Debug
out=${JARVIS_LIVE_OUT:-$root/.build/live}; mkdir -p $out
tap=$out/tap; port=8766; listen=28
[ -x $tap -a $tap -nt $here/tap.swift ] || swiftc -O $here/tap.swift -o $tap || exit 1
[ -f $out/voice.wav ] || python3 -I $here/voice.py "Type hello in the text box, then press the Play button." $out/voice.wav > $out/voice.end || exit 1
idle() { ioreg -c IOHIDSystem -r -d 1 | awk '/HIDIdleTime/ {printf "%.0f", $NF/1e9; exit}'; }
now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }

one() {
  local brain=$1 log=$out/$1 fx bd px j w
  rm -rf $log; mkdir -p $log; : > $log/proxy.log
  $bin/Fixture --above-backdrop > $log/fixture.log 2>&1 & fx=$!; sleep 1.5; $tap front $fx; sleep 1.3
  [ "$($tap owner 400 400)" = "$fx" ] || { echo "STOPPED: the test window is not on top"; kill $fx; return 1; }
  $bin/Fixture --backdrop > $log/backdrop.log 2>&1 & bd=$!
  for i in {1..25}; do [ "$($tap backdrop)" = 1 ] && break; sleep 0.2; done; sleep 0.5
  [ "$($tap backdrop)" = 1 ] || { echo "STOPPED: no backdrop"; kill $fx $bd; return 1; }
  $tap front $fx; sleep 0.8
  [ "$($tap owner 400 400)" = "$fx" ] || { echo "STOPPED: the test window is not on top"; kill $fx $bd; return 1; }
  ( tail -n0 -F $log/fixture.log 2>/dev/null | while IFS= read -r line; do print -r -- "$(now) $line"; done >> $log/events.log ) & w=$!
  local started=$(now)
  defaults write Jarvis modelSpeed $brain
  if [ -n "$JARVIS_LIVE_DIRECT" ]; then
    $bin/Jarvis -hear $out/voice.wav > $log/app.log 2>&1 & j=$!
  else
    python3 -I $here/proxy.py $port $log/proxy.log > $log/proxy.out 2>&1 & px=$!; sleep 0.5
    JARVIS_BASE_URL=http://127.0.0.1:$port $bin/Jarvis -hear $out/voice.wav > $log/app.log 2>&1 & j=$!
  fi
  sleep 1.5; $tap front $fx; print "front after Jarvis started: $($tap owner 400 400) (test window $fx)" > $log/front.txt
  sleep $listen
  kill $j; sleep 0.5; kill $fx $bd ${px:-}; pkill -P $w; kill $w 2>/dev/null
  defaults delete Jarvis modelSpeed 2>/dev/null
  /usr/bin/log show --start "$(date -r ${started%.*} '+%Y-%m-%d %H:%M:%S')" --info --predicate 'subsystem == "Jarvis"' --style compact \
    2>/dev/null > $log/jarvis.log
}

before=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier')
brains=(${@:-fastest})
for brain in $brains; do
  for i in {1..120}; do [ "$(idle)" -ge 50 ] && break; sleep 5; done
  [ "$(idle)" -ge 50 ] || { echo "STOPPED before $brain: somebody is using the Mac"; break; }
  one $brain
done
$tap front $before
python3 -I $here/report.py $out $brains
