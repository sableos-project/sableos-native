#!/bin/bash
# Runs on the build machine, with the Titan 2 in its own Android, on USB with
# USB debugging: records what Android and the modem tell each other when Wi-Fi
# calling starts, and how the network stands then. It changes nothing on the
# phone. Names, addresses and long numbers are left out of what it prints; the
# log itself is not kept.
#
#   android-wifi-calling.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
command -v adb >/dev/null || { echo "adb is not installed" >&2; exit 1; }
[ "$(adb get-state 2>/dev/null)" = device ] || { echo "No phone in Android on USB, or it has not allowed this computer" >&2; exit 1; }
work=$(mktemp -d)
recorder=
trap '[ -z "$recorder" ] || kill "$recorder" 2>/dev/null; rm -rf "$work"' EXIT
network() {
    adb shell 'echo "-- addresses"; ip addr; echo "-- rules"; ip rule; echo "-- routes"; ip route show table all; echo "-- routes 6"; ip -6 route show table all; echo "-- sockets"; cat /proc/net/udp /proc/net/udp6' 2>&1
}
network >"$work/before" || true
adb logcat -b radio -b main -b system -v time -T 1 >"$work/log" 2>/dev/null &
recorder=$!
cat >&2 <<'TEXT'
Recording. On the phone, one after the other:
  1. Turn Wi-Fi calling off in the SIM's settings, wait 5 seconds, turn it on.
  2. Turn airplane mode on, then Wi-Fi on.
  3. Wait until the phone shows Wi-Fi calling, make a short call, and hang up.
  4. Leave it so, and press Enter here.
TEXT
read -r _ </dev/tty
network >"$work/after" || true
sleep 1
kill "$recorder" 2>/dev/null || true
wait "$recorder" 2>/dev/null || true
recorder=
python3 -I "$here/android-wifi-calling.py" "$work/log" "$work/before" "$work/after"
echo "== done"
