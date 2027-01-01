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
# The page inside the app, checked by eye.
unset SIMCTL_CHILD_TRANSLATION_ONLY
SIMCTL_CHILD_WATCH=1 xcrun simctl launch "$device" "$bundle"
sleep 20
xcrun simctl io "$device" screenshot "$out/watch.png"
cp "$log" "$out/watch-log.txt"
grep "watch:" "$log" || echo "the page did not load (not fatal)"
echo "PASS"
