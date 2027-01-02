#!/bin/sh
# Runs on the phone as root, sent over ssh: which of its last starts ended
# without a shutdown, the last messages of those, and what a sudden restart
# left in memory. Long numbers and addresses are left out. It changes nothing.
#
#   ssh <phone> sh -s <sable/device/common/phone/restarts.sh
quiet='focaltech:|trustlet|rat-trace|prox_event|[ST]INFO-|RATIO-|blob data'
{
grep SABLE_COMMIT /etc/os-release
echo "== starts"
journalctl --list-boots --no-pager | tail -n 16
for boot in $(journalctl --list-boots --no-pager | awk '$1 < 0 { print $1 }' | tail -n 15); do
	# Said late in a shutdown, by the service manager.
	if journalctl -b "$boot" --no-pager -o cat _PID=1 | tail -n 400 |
		grep -qE 'Reached target (.*(Reboot|Power Off|Shutdown)|(reboot|poweroff|shutdown)\.target)|Shutting down|System is (rebooting|powering)'; then
		echo "== start $boot: ended with a shutdown"
	else
		echo "== start $boot: ENDED SUDDENLY"
		journalctl -b "$boot" --no-pager -o short-precise | grep -vE "$quiet" | tail -n 45
		# The same, as far as it reached the disk at once.
		id=$(journalctl --list-boots --no-pager | awk -v b="$boot" '$1 == b { print $2 }')
		words=/var/log/sable-last-words/$id.log
		[ ! -e "$words" ] || { echo "-- its last words"; tail -n 120 "$words" | tr -cd '\11\12\40-\176'; }
	fi
done
echo "== the sensor's driver"
journalctl -b --no-pager -o cat | grep -E "Suppressed [0-9]+ messages" | tail -n 5
echo "== left in memory"
find /sys/fs/pstore /var/lib/systemd/pstore -type f \( -name 'pmsg*' -o -name 'dmesg*' -o -name 'console*' \) -mtime -2 | sort | tail -n 6 |
	while read -r file; do
		echo "-- $file"
		tail -c 60000 "$file" | tr -cd '\11\12\40-\176'
	done
} 2>&1 | sed -E "s/[0-9]{7,}/<number>/g; s/([0-9a-f]{1,4}:){3,}[0-9a-f:]*/<ip>/g; s/([0-9]{1,3}\.){3}[0-9]{1,3}/<ip>/g" | cut -c1-300
