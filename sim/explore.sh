#!/bin/bash
# Opens the screens that need work and writes down how they are built.
RT=$1; L=$2; T=$3; OUT=$PWD/out/$L; mkdir -p "$OUT"
(brew install cameroncooke/axe/axe 2>&1 | tail -2); which axe
DEV=$(xcrun simctl create "S $L" com.apple.CoreSimulator.SimDeviceType.$T "$RT") || exit 1
xcrun simctl boot "$DEV"; xcrun simctl bootstatus "$DEV" -b > /dev/null; sleep 15
xcrun simctl install "$DEV" build/Bars.app; xcrun simctl ui "$DEV" appearance dark
open_app() { # name bundle page
  N=$1; xcrun simctl terminate "$DEV" $2 2>/dev/null
  env SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=$PWD/build/loader.dylib ${BASE:+X=1} ${BASE:-SIMCTL_CHILD_RGLIBS=$PWD/build/new.dylib} SIMCTL_CHILD_RGPAGE="$3" ${PROBE:+SIMCTL_CHILD_RGPROBE=$PROBE} SIMCTL_CHILD_RGDUMP="$OUT/$1" perl -e "alarm 60; exec @ARGV" xcrun simctl launch "$DEV" $2
  sleep 11; xcrun simctl io "$DEV" screenshot "$OUT/$N.png" >/dev/null 2>&1; }
tap() { # label or "x y", suffix
  if [[ "$1" =~ ^[0-9]+\ [0-9]+$ ]]; then set -- $1 "$2"; axe tap -x $1 -y $2 --udid "$DEV" 2>&1 | tail -1; else axe tap --label "$1" --udid "$DEV" 2>&1 | tail -1; fi; sleep 3; }
snap() { sleep 1; xcrun simctl io "$DEV" screenshot "$OUT/$N-$1.png" >/dev/null 2>&1; xcrun simctl spawn "$DEV" notifyutil -p rg.dump; sleep 2; }
PROBE=$OUT/probe.txt open_app settings com.apple.Preferences; tap General; snap general
open_app photos com.apple.mobileslideshow; tap Continue; tap Albums; snap albums; tap "60 270"; snap recents
open_app messages com.apple.MobileSMS; tap "200 190"; snap chat
open_app reminders com.apple.reminders; tap Continue; tap "Not Now"; snap home; tap "Reminders"; snap list
open_app files com.apple.DocumentsApp; tap Browse; snap browse; tap "On My iPhone"; snap onmy
open_app calendar com.apple.mobilecal; snap day
open_app browser com.stefanncm.bars browser; snap a
xcrun simctl spawn "$DEV" launchctl list | grep -i 'document' ; ps ax -o command | grep -i 'documentm' | grep -v grep | cut -c1-260
open_app weather com.stefanncm.bars weather; open_app findmy com.stefanncm.bars findmy
R=$(xcrun simctl list runtimes -j | python3 -c "import json,sys;print([x['runtimeRoot'] for x in json.load(sys.stdin)['runtimes'] if x['identifier']=='$RT'][0])")
find "$R/Applications" "$R/System/Library/PrivateFrameworks" "$R/System/Library/CoreServices" -maxdepth 4 \( -iname '*DocumentManager*' -o -iname 'SaveToFiles*' \) 2>/dev/null | cut -c1-260
xcrun simctl spawn "$DEV" log show --last 20m --predicate 'eventMessage CONTAINS "[Reglass]" AND process != "log"' --style compact 2>/dev/null | tail -40
for f in "$OUT"/*.txt; do echo "FILE $(basename "$f")"; gzip -9c "$f" | base64 | fold -w 4000 | sed "s/^/T64 $(basename "$f") /"; done
python3 sim/sheets.py "$OUT"; exit 0
