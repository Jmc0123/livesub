#!/bin/bash
# Opens the caption window over another app in an iPad simulator, which supports Picture in Picture.
# The screenshots are checked by eye.
#   window_test.sh boot | layouts <app> | sites <app>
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
if [ "$1" = layouts ]; then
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
# The page inside the app: both layouts over a still picture.
unset SIMCTL_CHILD_TRANSLATION_ONLY
# The bar hides 4 seconds after the video was enlarged, so the first picture of a layout has it and the second has not.
for layout in onVideo below; do
  SIMCTL_CHILD_WATCH=$layout xcrun simctl launch "$device" "$bundle"
  sleep 5
  xcrun simctl io "$device" screenshot "$out/watch-$layout.png"
  sleep 8
  xcrun simctl io "$device" screenshot "$out/watch-$layout-later.png"
  cp "$log" "$out/watch-$layout-log.txt"
  grep "watch:" "$log" || true
  xcrun simctl terminate "$device" "$bundle"
  grep -q "video enlarged" "$out/watch-$layout-log.txt" || { echo "FAIL: the video was not enlarged"; exit 1; }
done
echo "PASS"
exit
fi
# Real sites, turned to full screen and back. Bilibili sends browsers it takes for outdated to a download page under /blackboard/.
for page in "www.youtube.com/watch?v=aqz-KE-bpKQ" www.twitch.tv/ www.bilibili.com/ passport.bilibili.com/login; do
  name=site-${page%%/*}
  SIMCTL_CHILD_WATCH=site SIMCTL_CHILD_WATCH_URL="https://$page" xcrun simctl launch "$device" "$bundle"
  for _ in $(seq 110); do grep -q "video enlarged" "$log" 2>/dev/null && break; sleep 1; done
  sleep 2
  xcrun simctl io "$device" screenshot "$out/$name-full.png"
  for _ in $(seq 20); do grep -q "exitFullscreen" "$log" && break; sleep 1; done
  xcrun simctl io "$device" screenshot "$out/$name.png"
  cp "$log" "$out/$name-log.txt"
  xcrun simctl terminate "$device" "$bundle"
  grep "watch:" "$log" || true
  grep -q "watch: test page" "$log" || { echo "FAIL: $page was not opened"; exit 1; }
  if grep -q "test page.*blackboard" "$log"; then echo "FAIL: Bilibili turned the browser away"; exit 1; fi
  grep -q "requestFullscreen" "$log" || { echo "FAIL: full screen was not tried on $page"; exit 1; }
  if grep -Eq "requestFullscreen.* video [0-9]+x0$" "$log"; then echo "FAIL: full screen hides the video"; exit 1; fi
done
echo "PASS"
