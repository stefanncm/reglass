#!/bin/bash
# usage: run.sh <runtime id> <label> <device type>
RT=$1; L=$2; T=$3; OUT=$PWD/out/$L; mkdir -p "$OUT"
DEV=$(xcrun simctl create "SE $L" com.apple.CoreSimulator.SimDeviceType.$T "$RT") || exit 1
xcrun simctl boot "$DEV"; xcrun simctl bootstatus "$DEV" -b > /dev/null
sleep 20
xcrun simctl install "$DEV" build/Bars.app
shot() { # name, bundle, dylibs (comma separated), page, appearance
  xcrun simctl ui "$DEV" appearance "$5"
  xcrun simctl terminate "$DEV" "$2" 2>/dev/null
  local ins="" d; for d in ${3//,/ }; do ins="$ins${ins:+:}$PWD/build/$d"; done
  local env=(A=1); [ -n "$ins" ] && env=("SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=$PWD/build/loader.dylib" "SIMCTL_CHILD_RGLIBS=$ins")
  local pid=$(env "${env[@]}" SIMCTL_CHILD_RGPAGE="$4" xcrun simctl launch "$DEV" "$2" 2>&1 | awk '{print $NF}')
  sleep 8
  local state=gone main=-; kill -0 "$pid" 2>/dev/null && state=running
  # An app that is fine sits in its run loop. Give slow starts up to 40 more seconds.
  for t in 1 2 3 4 5; do
    [ $state = running ] || break
    sample "$pid" 1 -file /tmp/s.txt >/dev/null 2>&1
    awk '/^Call graph/{f=1;next} f&&/Thread_/{n++} n==1' /tmp/s.txt > /tmp/main.txt
    if grep -q '__CFRunLoopRun' /tmp/main.txt; then main="ok(try $t)"; break; fi
    main=STUCK; sleep 7
  done
  [ "$main" = STUCK ] && { echo "=== $1 main thread"; tail -25 /tmp/main.txt | cut -c1-170; }
  xcrun simctl io "$DEV" screenshot "$OUT/$1.png" >/dev/null 2>&1
  echo "RESULT $L $1 state=$state main=$main"
}
B=com.stefanncm.bars
shot "old-root" $B old.dylib root dark
for a in Preferences DocumentsApp; do shot "none-$a" com.apple.$a "" x dark; shot "old-$a" com.apple.$a old.dylib x dark; shot "new-$a" com.apple.$a new.dylib x dark; done
for p in root detail scroll toolbar; do shot "new-$p" $B new.dylib $p dark; done
for p in root detail; do shot "new-$p-light" $B new.dylib $p light; done
shot "gk+new-detail" $B glasskit.dylib,new.dylib detail dark
for a in MobileAddressBook Health mobilecal shortcuts reminders; do shot "new-$a" com.apple.$a new.dylib x dark; done
xcrun simctl spawn "$DEV" log show --last 30m --predicate 'eventMessage CONTAINS "RGCHECK" AND process != "log"' --style compact 2>/dev/null | grep RGCHECK | sed 's/^[^ ]* //' | cut -c1-200
xcrun simctl spawn "$DEV" log show --last 15m --predicate 'eventMessage CONTAINS "[Reglass]" AND process != "log"' --style compact 2>/dev/null | tail -40
for f in $(ls -t ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -4); do echo "=== crash $f"; grep -E '"(procName|type|signal|symbol)"' "$f" | head -30 | cut -c1-160; done
python3 sim/sheets.py "$OUT"
exit 0
