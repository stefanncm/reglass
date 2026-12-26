#!/bin/bash
# usage: run.sh <runtime id> <label>
RT=$1; L=$2; OUT=$PWD/out/$L; mkdir -p "$OUT"
DEV=$(xcrun simctl create "SE $L" com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation "$RT") || exit 0
xcrun simctl boot "$DEV"; xcrun simctl bootstatus "$DEV" -b > /dev/null
sleep 20
xcrun simctl install "$DEV" build/Bars.app
shot() { # name, bundle, dylib, page, appearance
  xcrun simctl ui "$DEV" appearance "$5"
  xcrun simctl terminate "$DEV" "$2" 2>/dev/null
  local env=(); [ -n "$3" ] && env=("SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=$PWD/build/$3")
  local pid=$(env "${env[@]}" SIMCTL_CHILD_RGPAGE="$4" xcrun simctl launch "$DEV" "$2" 2>&1 | awk '{print $NF}')
  sleep 7
  local state=gone cpu=-; if kill -0 "$pid" 2>/dev/null; then cpu=$(ps -o %cpu= -p "$pid" | tr -d ' '); state=running; fi
  local stuck=no; if [ $state = running ] && [ "${cpu%.*}" -gt 60 ]; then sleep 4; cpu=$(ps -o %cpu= -p "$pid" | tr -d ' '); [ "${cpu%.*}" -gt 60 ] && { stuck=YES; sample "$pid" 2 -file "$OUT/$1.sample.txt" >/dev/null 2>&1; }; fi
  xcrun simctl io "$DEV" screenshot "$OUT/$1.png" >/dev/null 2>&1
  echo "RESULT $L $1 state=$state cpu=$cpu stuck=$stuck"
}
for p in root detail; do shot "old-$p" com.stefanncm.bars old.dylib $p dark; done
for p in root scroll detail toolbar tab3; do shot "none-$p" com.stefanncm.bars "" $p dark; shot "new-$p" com.stefanncm.bars new.dylib $p dark; done
for p in root detail; do shot "new-$p-light" com.stefanncm.bars new.dylib $p light; done
for a in com.apple.Preferences com.apple.MobileAddressBook com.apple.DocumentsApp com.apple.reminders com.apple.mobileslideshow com.apple.mobilecal com.apple.Health com.apple.shortcuts com.apple.Maps; do
  shot "old-$a" $a old.dylib x dark; shot "new-$a" $a new.dylib x dark
done
xcrun simctl spawn "$DEV" log show --last 15m --predicate 'eventMessage CONTAINS "[Reglass]"' --style compact 2>/dev/null | tail -40 | tee "$OUT/log.txt"
for f in "$OUT"/*.sample.txt; do [ -f "$f" ] && { echo "=== $f"; grep -nE 'old\.dylib|new\.dylib' "$f" | head -25; }; done
cp ~/Library/Logs/DiagnosticReports/*.ips "$OUT/" 2>/dev/null
xcrun simctl shutdown "$DEV"; xcrun simctl delete "$DEV"
