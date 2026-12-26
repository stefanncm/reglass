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
  sleep 7
  local state=gone main=-; kill -0 "$pid" 2>/dev/null && state=running
  if [ $state = running ]; then
    sample "$pid" 1 -file /tmp/s.txt >/dev/null 2>&1
    # an app that is fine spends its time waiting for touches in mach_msg
    main=$(awk '/Call graph/{f=1} f&&/com.apple.main-thread/{t=$1; next} f&&t&&/mach_msg2?_trap/&&!d{d=1; print $0} /Thread_/&&t&&!/main-thread/{exit}' /tmp/s.txt | grep -oE '[0-9]+ +(__)?mach_msg' | head -1)
    [ -z "$main" ] && { main=BUSY; cp /tmp/s.txt "$OUT/$1.sample.txt"; }
  fi
  xcrun simctl io "$DEV" screenshot "$OUT/$1.png" >/dev/null 2>&1
  echo "RESULT $L $1 state=$state main=$main"
}
B=com.stefanncm.bars
for n in 1 2; do shot "old-root-$n" $B old.dylib root dark; done
for a in Preferences DocumentsApp Health; do shot "old-$a" com.apple.$a old.dylib x dark; done
shot "none-root" $B "" root dark
for p in root detail scroll toolbar tab3; do shot "new-$p" $B new.dylib $p dark; done
for p in root detail; do shot "new-$p-light" $B new.dylib $p light; done
shot "gk+new-detail" $B glasskit.dylib,new.dylib detail dark
for a in Preferences MobileAddressBook DocumentsApp Health mobilecal shortcuts; do shot "new-$a" com.apple.$a new.dylib x dark; done
xcrun simctl spawn "$DEV" log show --last 15m --predicate 'eventMessage CONTAINS "[Reglass]" AND process != "log"' --style compact 2>/dev/null | tail -40
for f in "$OUT"/*.sample.txt; do [ -f "$f" ] && { echo "=== $f"; awk '/Call graph/{f=1} f' "$f" | head -70 | cut -c1-190; }; done
for f in $(ls -t ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -4); do echo "=== crash $f"; grep -E '"(procName|type|signal|symbol)"' "$f" | head -30 | cut -c1-160; done
python3 sim/sheets.py "$OUT"
exit 0
