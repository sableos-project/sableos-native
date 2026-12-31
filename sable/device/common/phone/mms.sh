#!/bin/sh
# Runs on the phone, sent over ssh: what picture messages depend on, and what
# the log says of them. Long numbers and addresses are left out. It changes no
# setting; asking the MMS service has it start if it does not run.
#
#   ssh <phone> sh -s <sable/device/common/phone/mms.sh
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
B="busctl --user"
[ "$(id -u)" = 0 ] && B="busctl --user --machine=user@"
{
grep SABLE_COMMIT /etc/os-release
for f in /home/*/.local/state/marathon/sims /home/*/.local/state/marathon/mms-*; do echo "== $f"; cat "$f"; done
echo "== mmsd"
pgrep -af mmsd
$B call org.ofono.mms /org/ofono/mms org.ofono.mms.Manager GetServices
$B call org.ofono.mms /org/ofono/mms org.ofono.mms.ModemManager ViewSettings
echo "== modems"
mmcli -L
for m in $(mmcli -L | sed -n "s|.*Modem/\([0-9]*\).*|\1|p"); do
mmcli -m "$m" | grep -iE "state|slot|sim|bearer|operator|registration|device:"
for b in $(mmcli -m "$m" | grep -o "Bearer/[0-9]*" | sort -u | cut -d/ -f2); do mmcli -b "$b" | grep -iE "connected|apn|interface|error"; done
done
echo "== carrier"
# Any HTTP answer will do: the carrier is there on that connection.
url=$(head -n 1 /home/*/.local/state/marathon/mms-automatic)
for i in $(ls /sys/class/net | grep -E "^(wwan|ccmni)"); do
[ -n "$(ip -o addr show dev "$i" scope global)" ] || continue
ip -o addr show dev "$i" scope global | sed "s/ *\(inet6*\) .*/ \1/"
curl -sS -m 15 -o /dev/null --interface "$i" -w "$i: HTTP %{http_code}\n" "$url"
done
echo "== log"
journalctl -b --no-pager -o short | grep -iE "mmsd|mms-bearer|telephonyd|\[mms\]" | grep -v "sudo" | tail -80
} 2>&1 | sed -E "s/[0-9]{7,}/<number>/g; s/([0-9a-f]{1,4}:){3,}[0-9a-f:]*/<ip>/g; s/([0-9]{1,3}\.){3}[0-9]{1,3}/<ip>/g" | cut -c1-300
