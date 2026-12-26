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
no() { for l in "Don’t Allow" "Allow While Using App" "Continue" "Not Now"; do axe tap --label "$l" --udid "$DEV" >/dev/null 2>&1 && { echo "$N: closed '$l'"; sleep 2; }; done; }
B=com.stefanncm.bars
for p in weather findmy youtube youtubemusic filter scroll; do open_app $p $B $p; done
open_app settings com.apple.Preferences
open_app photos com.apple.mobileslideshow; no; tap Albums; no; snap albums; tap "60 270"; snap recents
open_app messages com.apple.MobileSMS; no; tap "200 190"; snap chat
open_app reminders com.apple.reminders; no; no; snap list
open_app files com.apple.DocumentsApp; no; tap Browse; snap browse; tap "On My iPhone"; snap onmy
for f in "$OUT"/files-browse.png; do axe describe-ui --udid "$DEV" 2>/dev/null | grep -o '"AXLabel" : "[^"]*"' | head -40; done
xcrun simctl spawn "$DEV" launchctl setenv RGLIBS "$PWD/build/new.dylib"; xcrun simctl spawn "$DEV" launchctl setenv DYLD_INSERT_LIBRARIES "$PWD/build/loader.dylib"
pkill -f DocumentManager.Service; sleep 1
open_app browser $B browser; snap a
for p in $(pgrep -f DocumentManager.Service); do vmmap $p 2>/dev/null | grep -m2 -E 'new.dylib|loader.dylib' | cut -c1-200; done
xcrun simctl spawn "$DEV" log show --last 20m --predicate 'eventMessage CONTAINS "[Reglass]" AND process != "log"' --style compact 2>/dev/null | tail -40
for f in "$OUT"/*.txt; do echo "FILE $(basename "$f")"; gzip -9c "$f" | base64 | fold -w 4000 | sed "s/^/T64 $(basename "$f") /"; done
python3 sim/sheets.py "$OUT"; exit 0
