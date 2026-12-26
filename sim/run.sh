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
  local env=("SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=$PWD/build/loader.dylib"); [ -n "$ins" ] && env=("SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=$PWD/build/loader.dylib" "SIMCTL_CHILD_RGLIBS=$ins")
  local pid=$(env "${env[@]}" SIMCTL_CHILD_RGPAGE="$4" ${TORTURE:+SIMCTL_CHILD_RGTORTURE=1} SIMCTL_CHILD_RGDUMP="$OUT/$1.dump.txt" perl -e "alarm 60; exec @ARGV" xcrun simctl launch "$DEV" "$2" 2>&1 | awk '{print $NF}')
  [ -n "$URL" ] && { sleep 3; perl -e "alarm 20; exec @ARGV" xcrun simctl openurl "$DEV" "$URL"; }
  sleep 9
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
for p in root detail scroll toolbar late own shrink shrinkback; do shot "new-$p" $B new.dylib $p dark; done
for p in toolbar shrink; do shot "new-$p-light" $B new.dylib $p light; done
for a in mobilecal shortcuts DocumentsApp MobileSMS MobileAddressBook Health; do shot "new-$a" com.apple.$a new.dylib x dark; done
shot "gk+new-mobilecal" com.apple.mobilecal glasskit.dylib,new.dylib x dark
TORTURE=1 shot "torture-new-root" $B new.dylib root dark
TORTURE=1 shot "torture-new-detail" $B new.dylib detail dark
TORTURE=1 shot "torture-011-root" $B old.dylib root dark
for n in 1 2 3; do shot "after-011-$n" $B old.dylib root dark; done
xcrun simctl spawn "$DEV" log show --last 30m --predicate 'eventMessage CONTAINS "RGCHECK" AND process != "log"' --style compact 2>/dev/null | grep RGCHECK | sed 's/^[^ ]* //' | cut -c1-200
xcrun simctl spawn "$DEV" log show --last 15m --predicate 'eventMessage CONTAINS "[Reglass]" AND process != "log"' --style compact 2>/dev/null | tail -40
for f in $(ls -t ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -4); do echo "=== crash $f"; grep -E '"(procName|type|signal|symbol)"' "$f" | head -30 | cut -c1-160; done
python3 sim/sheets.py "$OUT"
exit 0
