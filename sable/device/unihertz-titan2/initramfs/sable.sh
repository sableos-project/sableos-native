# SPDX-License-Identifier: Apache-2.0
# Sourced by the initramfs's rootlib.sh (titan2.sh adds the line that does it).
# Serlk's t2_install_guard sets up an Alpine with OpenRC and puts a wrapper in
# place of /bin/mount. SableOS starts with systemd, which has units of its own
# for the network over USB and for growing the file system, and needs
# util-linux's mount. What keeps Android's partitions safe stays as it is: the
# kernel's read-only lock, set before the system starts.
sable_install_guard() {
	mkdir -p "$NR/usr/lib/t2" "$NR/etc/udev/rules.d"
	cp /etc/t2/lib.sh "$NR/usr/lib/t2/lib.sh"
	cp /sbin/t2-hotplug "$NR/usr/bin/t2-hotplug"
	cp /usr/bin/t2-reboot "$NR/usr/bin/t2-reboot"
	chmod 755 "$NR/usr/bin/t2-hotplug" "$NR/usr/bin/t2-reboot"
	echo 'ACTION=="add|change", SUBSYSTEM=="block", KERNEL!="nbd*|loop*|zram*|ram*", RUN+="/usr/bin/t2-hotplug %k"' \
		>"$NR/etc/udev/rules.d/00-t2-roguard.rules"
}
