#!/bin/bash
# usage: run.sh <runtime id> <label>
RT=$1; L=$2; OUT=$PWD/out/$L; mkdir -p "$OUT"
DEV=$(xcrun simctl create "SE $L" com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation "$RT") || exit 1
xcrun simctl boot "$DEV"; xcrun simctl bootstatus "$DEV" -b > /dev/null
sleep 20
xcrun simctl install "$DEV" build/Bars.app
shot() { # name, bundle, dylibs (comma separated), page, appearance
  xcrun simctl ui "$DEV" appearance "$5"
  xcrun simctl terminate "$DEV" "$2" 2>/dev/null
  local ins="" d; for d in ${3//,/ }; do ins="$ins${ins:+:}$PWD/build/$d"; done
  local env=(A=1); [ -n "$ins" ] && env=("SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=$ins")
  local pid=$(env "${env[@]}" SIMCTL_CHILD_RGPAGE="$4" xcrun simctl launch "$DEV" "$2" 2>&1 | awk '{print $NF}')
  sleep 7
  local state=gone loaded=0 main=-; kill -0 "$pid" 2>/dev/null && state=running
  if [ $state = running ]; then
    sample "$pid" 1 -file /tmp/s.txt >/dev/null 2>&1
    loaded=$(grep -cE 'build/(old|new|glasskit)\.dylib$' /tmp/s.txt)
    # an app that is fine spends its time waiting for touches in mach_msg
    main=$(awk '/Call graph/{f=1} f&&/com.apple.main-thread/{t=$1; next} f&&t&&/mach_msg2?_trap/&&!d{d=1; print $0} /Thread_/&&t&&!/main-thread/{exit}' /tmp/s.txt | grep -oE '[0-9]+ +(__)?mach_msg' | head -1)
    [ -z "$main" ] && { main=BUSY; cp /tmp/s.txt "$OUT/$1.sample.txt"; }
  fi
  xcrun simctl io "$DEV" screenshot "$OUT/$1.png" >/dev/null 2>&1
  echo "RESULT $L $1 state=$state loaded=$loaded main=$main"
}
B=com.stefanncm.bars
for p in root detail; do shot "gk-$p" $B glasskit.dylib $p dark; shot "gk+old-$p" $B glasskit.dylib,old.dylib $p dark; shot "old+gk-$p" $B old.dylib,glasskit.dylib $p dark; shot "gk+new-$p" $B glasskit.dylib,new.dylib $p dark; done
for p in root detail; do shot "old-$p" $B old.dylib $p dark; done
for p in root scroll detail toolbar tab3; do shot "none-$p" $B "" $p dark; shot "new-$p" $B new.dylib $p dark; done
for p in root detail; do shot "new-$p-light" $B new.dylib $p light; done
for a in Preferences MobileAddressBook DocumentsApp reminders mobileslideshow; do
  shot "none-$a" com.apple.$a "" x dark; shot "old-$a" com.apple.$a old.dylib x dark; shot "gk+old-$a" com.apple.$a glasskit.dylib,old.dylib x dark; shot "new-$a" com.apple.$a new.dylib x dark; shot "gk+new-$a" com.apple.$a glasskit.dylib,new.dylib x dark
done
xcrun simctl spawn "$DEV" log show --last 15m --predicate 'eventMessage CONTAINS "[Reglass]" AND process != "log"' --style compact 2>/dev/null | tail -40
for f in "$OUT"/*.sample.txt; do [ -f "$f" ] && { echo "=== $f"; awk '/Call graph/{f=1} f' "$f" | head -70 | cut -c1-190; }; done
for f in $(ls -t ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -4); do echo "=== crash $f"; grep -E '"(procName|type|signal|symbol)"' "$f" | head -30 | cut -c1-160; done
python3 sim/sheets.py "$OUT"
exit 0
