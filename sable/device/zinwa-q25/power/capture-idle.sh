#!/usr/bin/env bash
# Invoked as a child process, not sourced. No persistent connection to the phone.
PKG=$(cd "$(dirname "$0")" && pwd) || exit 1
stop() { echo "STOP: $*" >&2; exit 1; }
[ "$#" = 3 ] || stop "usage: bash capture-idle.sh start|end LABEL PHONE"
phase=$1 label=$2 phone=$3
[[ "$phase" = start || "$phase" = end ]] || stop "phase must be start or end"
[[ "$label" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$ ]] || stop "invalid label"
[[ "$phone" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] || stop "invalid phone address"
umask 077
dir="$HOME/q25-power-logs/$label"
mkdir -p "$dir" || stop "cannot create log directory"
target="$dir/$phase.log"
[ ! -e "$target" ] && [ ! -L "$target" ] || stop "$target exists; choose a new label, never overwrite an endpoint"
if [ "$phase" = end ]; then
    [ -s "$dir/start.log" ] && grep -qx '=== snapshot complete ===' "$dir/start.log" ||
        stop "no complete start log for this label"
fi
tmp=$(mktemp "$dir/.$phase.XXXXXX") || stop "cannot create temporary log"
ssh -o ConnectTimeout=15 -o ControlMaster=no -o ControlPath=none -o ControlPersist=no "user@$phone" 'sh -s' < "$PKG/idle-snapshot.sh" | tee "$tmp"
rc=("${PIPESTATUS[@]}")
if [ "${rc[0]}" != 0 ] || [ "${rc[1]}" != 0 ] || ! grep -qx '=== snapshot complete ===' "$tmp"; then
    echo "Partial collection: $tmp" >&2
    stop "capture did not complete; SSH exit ${rc[0]}, tee exit ${rc[1]}"
fi
ln "$tmp" "$target" || stop "endpoint already exists or could not be written; preserved $tmp"
rm -- "$tmp" || stop "could not remove temporary log (endpoint saved)"
echo "PASS: $target"
if [ "$phase" = start ]; then
    echo 'Lock the unplugged phone now and leave it alone for at least 60 minutes.'
else
    echo 'Both endpoints captured; run compare-idle.py with this start and end log.'
fi
