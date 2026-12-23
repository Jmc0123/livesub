#!/bin/bash
# Launches the app in a simulator, feeds it synthetic speech and checks that it survives.
# Speech and translation models may be missing in a simulator, so their results are only reported.
set -euo pipefail
app="$1"
bundle=io.github.livesub.app
out=smoke
mkdir -p "$out"

device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
groups = json.load(sys.stdin)["devices"]
names = [d for runtime in sorted(groups) if "iOS" in runtime for d in groups[runtime] if d["name"].startswith("iPhone")]
print(names[-1]["udid"])')
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl install "$device" "$app"
pid=$(xcrun simctl launch "$device" "$bundle" | awk '{print $2}')
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
log="$data/Documents/livesub-log.txt"

for _ in $(seq 30); do grep -q "listener ready" "$log" 2>/dev/null && break; sleep 1; done

say -o "$out/speech.wav" --data-format=LEI16@16000 \
  "Hello everyone, welcome back to the stream. Today we are going to play a new game, and I think it will be really fun."
python3 scripts/send_audio.py "$out/speech.wav"
sleep 3
xcrun simctl io "$device" screenshot "$out/screen.png" >/dev/null 2>&1
sleep 6
cp "$log" "$out/app-log.txt"
cat "$out/app-log.txt"

kill -0 "$pid" || { echo "FAIL: the app is no longer running"; exit 1; }
grep -q "extension connected" "$log" || { echo "FAIL: no audio connection"; exit 1; }
grep -Eq "alive .* audio [1-9]" "$log" || { echo "FAIL: audio was not received"; exit 1; }
echo "PASS"
