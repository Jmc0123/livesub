#!/bin/bash
# Opens the caption window over another app in an iPad simulator, which supports Picture in Picture.
# The screenshots are checked by eye.
#   window_test.sh boot | run <app>
set -euo pipefail
bundle=io.github.livesub.app
out="$PWD/window"
mkdir -p "$out"
if [ "$1" = boot ]; then
  xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
pads = [d for r in sorted(groups) if "iOS" in r for d in groups[r] if d["name"].startswith("iPad")]
print(pads[-1]["udid"]); print(pads[-1]["name"], file=sys.stderr)' > "$out/device.txt"
  xcrun simctl boot "$(cat "$out/device.txt")"
  exit
fi
device=$(cat "$out/device.txt")
xcrun simctl bootstatus "$device" | tail -n 2
xcrun simctl ui "$device" appearance light || true
xcrun simctl install "$device" "$2"
log="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents/livesub-log.txt"
for layout in both translation; do
  if [ $layout = translation ]; then export SIMCTL_CHILD_TRANSLATION_ONLY=1; fi
  SIMCTL_CHILD_OPEN_WINDOW=1 xcrun simctl launch "$device" "$bundle"
  sleep 8
  xcrun simctl launch "$device" com.apple.Preferences
  sleep 4
  xcrun simctl io "$device" screenshot "$out/$layout.png"
  xcrun simctl terminate "$device" "$bundle"
  # The app starts a new log at every launch.
  cp "$log" "$out/$layout-log.txt"
  cat "$log"
  grep -q "PiP started" "$log" || { echo "FAIL: the caption window did not open"; exit 1; }
  xcrun simctl terminate "$device" com.apple.Preferences
  sleep 2
done
# The page inside the app: a real site first, then both layouts over a still picture.
unset SIMCTL_CHILD_TRANSLATION_ONLY
# The bar hides 4 seconds after the video was enlarged, so the first picture of a layout has it and the second has not.
for layout in site onVideo below; do
  SIMCTL_CHILD_WATCH=$layout xcrun simctl launch "$device" "$bundle"
  if [ $layout = site ]; then sleep 15; else sleep 5; fi
  xcrun simctl io "$device" screenshot "$out/watch-$layout.png"
  if [ $layout != site ]; then sleep 8; xcrun simctl io "$device" screenshot "$out/watch-$layout-later.png"; fi
  cp "$log" "$out/watch-$layout-log.txt"
  grep "watch:" "$log" || true
  xcrun simctl terminate "$device" "$bundle"
  if [ $layout != site ]; then
    grep -q "video enlarged" "$out/watch-$layout-log.txt" || { echo "FAIL: the video was not enlarged"; exit 1; }
  fi
done
# Bilibili sends browsers it takes for outdated to a download page under /blackboard/.
for page in www.bilibili.com/ passport.bilibili.com/login www.youtube.com/; do
  name=site-${page%%.bili*}
  name=${name%%/*}
  SIMCTL_CHILD_WATCH=site SIMCTL_CHILD_WATCH_URL="https://$page" xcrun simctl launch "$device" "$bundle"
  sleep 18
  xcrun simctl io "$device" screenshot "$out/$name.png"
  cp "$log" "$out/$name-log.txt"
  xcrun simctl terminate "$device" "$bundle"
  grep "watch: test page" "$log" || { echo "FAIL: $page was not opened"; exit 1; }
  if grep -q "test page.*blackboard" "$log"; then echo "FAIL: Bilibili turned the browser away"; exit 1; fi
done
echo "PASS"
