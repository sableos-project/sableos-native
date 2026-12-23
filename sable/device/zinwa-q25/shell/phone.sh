#!/bin/sh
# Runs on the phone as root, sent by q25-shell.sh: puts the copied shell over
# the installed one, at the given DPI, with bind mounts, which a restart takes
# away. Goes back by itself if the new shell does not stay up.
set -eu
installed=/usr/bin/marathon-shell-bin
dev=/var/lib/marathon/dev
ours=$dev/marathon-shell-bin
# The Q25's session scripts, which set the screen's DPI for the shell and apps.
sessions=/usr/libexec/marathon/q25-shell-session

unmount() {
	for file in "$installed" "$sessions.gpu" "$sessions.software"; do
		# Lazily: the running shell holds it.
		while grep -q " $file " /proc/self/mountinfo; do
			umount -l "$file"
		done
	done
}

# The session scripts with the design's DPI in place of Marathon's.
set_dpi() {
	for file in "$sessions.gpu" "$sessions.software"; do
		[ -f "$file" ] || continue
		sed "s/^export MARATHON_FORCE_DPI=.*/export MARATHON_FORCE_DPI=$1/" "$file" >"$dev/${file##*/}"
		chmod 755 "$dev/${file##*/}"
		mount --bind "$dev/${file##*/}" "$file"
	done
}

shell_pid() {
	pgrep -f "^$installed" | head -n 1
}

revert() {
	unmount
	systemctl restart greetd
}

case $1 in
deploy)
	unmount
	mkdir -p "$dev"
	install -m 755 /tmp/marathon-shell-bin.sable "$ours"
	rm -f /tmp/marathon-shell-bin.sable
	mount --bind "$ours" "$installed"
	set_dpi "$2"
	systemctl restart greetd
	echo "Starting the SableOS shell. Checking for 30 seconds that it stays up..."
	sleep 15
	first=$(shell_pid || true)
	sleep 15
	second=$(shell_pid || true)
	# The shell marks its first frame there.
	if [ -z "$first" ] || [ "$first" != "$second" ] || ! ls /run/user/*/marathon-shell-ready >/dev/null 2>&1; then
		revert
		echo "It did not stay up, so the phone is back on the installed shell. Its last messages:"
		journalctl -b -t marathon-shell-session -t marathon-shell-bin -t greetd --no-pager 2>/dev/null | tail -n 30
		exit 1
	fi
	echo "The phone runs the SableOS shell until you restart it or run revert."
	;;
revert)
	revert
	echo "The phone runs the installed shell."
	;;
esac
