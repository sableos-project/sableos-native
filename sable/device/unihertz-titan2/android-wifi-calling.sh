#!/bin/bash
# Runs on the build machine, with the Titan 2 in its own Android, on USB with
# USB debugging: records what Android tells the modem when Wi-Fi calling starts.
# It changes nothing on the phone. Names, addresses and long numbers are left
# out of what it prints; the log itself is not kept.
#
#   android-wifi-calling.sh
set -euo pipefail
command -v adb >/dev/null || { echo "adb is not installed" >&2; exit 1; }
[ "$(adb get-state 2>/dev/null)" = device ] || { echo "No phone in Android on USB, or it has not allowed this computer" >&2; exit 1; }
raw=$(mktemp)
trap 'rm -f "$raw"' EXIT
echo "Now, on the phone: turn Wi-Fi off, wait 10 seconds, and turn it on again."
echo "Recording for 90 seconds..."
timeout 90 adb logcat -b radio -b main -b system -v time -T 1 >"$raw" || true
echo "== $(wc -l <"$raw") lines, of which count:"
python3 -I - "$raw" <<'PY'
import re, sys
want = re.compile(r"EWIFI|EWFC|EIWL|EEPDG|EXFRM|EIMSCFG|EIMSGEO|EIPSPI|\+EIF|EIMSPDN|CIREG|ENATT|iwlan|epdg|WFC_|ims_pdn|wfc", re.I)
last, count = None, 0
for line in open(sys.argv[1], errors="replace"):
    if not want.search(line):
        continue
    line = line.rstrip()
    line = re.sub(r'(EWIFI(?:ASC|MAC)[^"]*"[^"]*"[^"]*)"[^"]*"', r'\1"<name>"', line)
    line = re.sub(r"(?i)(ssid[=: ]+)[^,;}]+", r"\1<name>", line)
    line = re.sub(r"(?i)\b(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\b", "<mac>", line)
    line = re.sub(r"\b\d{1,3}(?:\.\d{1,3}){3}\b", "<ip>", line)
    stamp, rest = line[:18], line[18:]
    rest = re.sub(r"(?i)(?<![\w:])(?:[0-9a-f]{0,4}:){3,}[0-9a-f]{0,4}(?![\w:])", "<ip6>", rest)
    rest = re.sub(r"\S+@\S+", "<address>", rest)
    rest = re.sub(r"[+]?\d{7,}", "<number>", rest)[:300]
    if rest == last:
        continue
    last, count = rest, count + 1
    if count > 500:
        print("... and more")
        break
    print(stamp + rest)
PY
echo "== done"
