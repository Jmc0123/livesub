#!/bin/bash
# Launches the app in a simulator, feeds it synthetic speech and checks that it survives.
# Speech and translation models may be missing in a simulator, so their results are only reported.
#
#   smoke_test.sh boot        start a simulator (slow the first time, so run it alongside the build)
#   smoke_test.sh run <app>   install, launch and test
set -euo pipefail
bundle=io.github.livesub.app
out="$PWD/smoke"
mkdir -p "$out"
step() { echo "[$(date +%T)] $*"; }

if [ "$1" = boot ]; then
  xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
phones = [d for runtime in sorted(groups) if "iOS" in runtime for d in groups[runtime] if d["name"].startswith("iPhone")]
# Foldable phones have two displays, which breaks the screenshot command.
pros = [d for d in phones if d["name"].endswith(" Pro")]
print((pros or phones)[-1]["udid"])' > "$out/device.txt"
  say -o "$out/speech.wav" --data-format=LEI16@16000 \
    "Hello everyone, welcome back to the stream. Today we are going to play a new game, and I think it will be really fun."
  step "speech ready, booting"
  xcrun simctl boot "$(cat "$out/device.txt")"
  exit
fi

app="$2"
device=$(cat "$out/device.txt")
step "waiting for simulator"
xcrun simctl bootstatus "$device" | tail -n 3
step "installing"
xcrun simctl install "$device" "$app"
# Pictures for the guide come first, before the permission dialog opens.
SIMCTL_CHILD_GUIDE=1 xcrun simctl launch "$device" "$bundle" -AppleLanguages "(zh-Hans)"
sleep 4
xcrun simctl io "$device" screenshot "$out/guide-zh.png" || step "screenshot failed (not fatal)"
xcrun simctl terminate "$device" "$bundle"
SIMCTL_CHILD_GUIDE=1 SIMCTL_CHILD_ENGLISH=1 xcrun simctl launch "$device" "$bundle"
sleep 4
xcrun simctl io "$device" screenshot "$out/guide-en.png" || step "screenshot failed (not fatal)"
xcrun simctl terminate "$device" "$bundle"
# Installing again brings back the first settings.
xcrun simctl uninstall "$device" "$bundle"
xcrun simctl install "$device" "$app"
# As on a Chinese device, so the first screenshots show the Chinese interface.
pid=$(SIMCTL_CHILD_PRESS_START=1 SIMCTL_CHILD_RECOGNITION=vocabulary xcrun simctl launch "$device" "$bundle" -AppleLanguages "(zh-Hans)" | awk '{print $2}')
log="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents/livesub-log.txt"
# Always keep the app's own log, even when a later step fails.
keep_log() { [ -f "$out/app-log.txt" ] || { cp "$log" "$out/app-log.txt" && cat "$log"; }; }
trap keep_log EXIT

step "launched, pid $pid"
for _ in $(seq 30); do grep -q "listener ready" "$log" 2>/dev/null && break; sleep 1; done
sleep 4
xcrun simctl io "$device" screenshot "$out/start.png" || step "screenshot failed (not fatal)"
python3 scripts/send_audio.py "$out/speech.wav"
sleep 2
xcrun simctl io "$device" screenshot "$out/screen.png" || step "screenshot failed (not fatal)"
# The app logs a summary every ten seconds.
for _ in $(seq 15); do grep -Eq "alive .* audio [1-9]" "$log" && break; sleep 1; done
step "checking"

kill -0 "$pid" || { echo "FAIL: the app is no longer running"; exit 1; }
grep -q "extension connected" "$log" || { echo "FAIL: no audio connection"; exit 1; }
grep -Eq "alive .* audio [1-9]" "$log" || { echo "FAIL: audio was not received"; exit 1; }
grep -q "start button: pressed" "$log" || { echo "FAIL: the start button did nothing"; exit 1; }
# The next launch starts a new log.
keep_log
# Second launch: the English interface, to be checked by eye.
xcrun simctl terminate "$device" "$bundle"
SIMCTL_CHILD_ENGLISH=1 xcrun simctl launch "$device" "$bundle"
sleep 4
xcrun simctl io "$device" screenshot "$out/english.png" || step "screenshot failed (not fatal)"
# Leaving the app shows the home screen, where the app icon can be checked by eye.
xcrun simctl terminate "$device" "$bundle"
sleep 2
xcrun simctl io "$device" screenshot "$out/home.png" || step "screenshot failed (not fatal)"
echo "PASS"
