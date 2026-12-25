#!/bin/sh
# Runs on the phone as root, sent by q25-shell.sh. Puts a SableOS root image
# next to the system that runs, and has the next start boot it with Marathon's
# own updater, which goes back by itself after three starts that fail.
#
#   install.sh install IMAGE.ext4.zst ZST_SHA256 EXT4_SHA256
#   install.sh uninstall
set -eu
esp=${SABLE_ESP:-/boot}
carrier=${SABLE_CARRIER:-/.q25-carrier/root}
updater=${SABLE_UPDATER:-/usr/libexec/marathon/q25-root-install}
cmdline=${SABLE_CMDLINE:-/proc/cmdline}
os_release=${SABLE_OS_RELEASE:-/etc/os-release}
remount=${SABLE_REMOUNT:-1}
images=$carrier/var/lib/marathon/images
ours=$carrier/var/lib/marathon/sable-images
entries=$esp/loader/entries

die() { echo "$*" >&2; exit 1; }

[ -d "$images" ] && [ -d "$entries" ] || die "This phone does not have Marathon's storage layout. Nothing was changed."

# The root image an entry, or the running system, boots.
root_of() { sed -n 's/.*q25\.rootfs_file=\([^ ]*\).*/\1/p' "$1" | head -n 1 | sed 's|.*/||'; }

is_ours() { [ -f "$ours" ] && grep -qxF "$1" "$ours"; }

# SableOS images that no start entry names and that do not run.
prune() {
	[ -f "$ours" ] || return 0
	# Not `image`: sh has one scope, and install's would be gone.
	while read -r old; do
		if [ -f "$images/$old" ] && [ "$old" != "$(root_of "$cmdline")" ] &&
			! grep -qsF "/$old" "$entries"/*.conf; then
			rm -f "$images/$old"
			echo "Removed the older $old"
		fi
	done <"$ours"
}

# The updater looks for a newer image under the names in the running system's
# os-release. Those are Marathon's before the first SableOS that names itself,
# and an older release's after it, so while it looks the file has the new
# image's.
arm() {
	names=${image%_*}
	os=$(mktemp)
	sed -e '/^VARIANT_ID=/d' -e '/^VERSION_ID=/d' "$os_release" >"$os"
	printf 'VARIANT_ID=sableos\nVERSION_ID=%s\n' "${names##*_}" >>"$os"
	chmod 644 "$os"
	mount --bind "$os" "$os_release" || return 1
	armed=0
	"$updater" arm || armed=1
	umount "$os_release"
	rm -f "$os"
	return $armed
}

install() {
	packed=$1
	image=${packed##*/}
	image=${image%.zst}
	trap 'rm -f "$packed" "$images/.sable-new"' EXIT
	case $image in
	zinwa-q25_sableos_[0-9]*_[0-9]*.ext4) ;;
	*) die "$image is not a Q25 image." ;;
	esac
	[ ! -e "$images/$image" ] || die "$image is on the phone already. Nothing was changed."
	prune
	free=$(df -k "$images" | awk 'END { print $(NF - 2) }')
	[ "$free" -gt 5000000 ] || die "The phone needs 5 GB free and has $((free / 1000000)) GB. Nothing was changed."
	[ "$(sha256sum <"$packed" | cut -d' ' -f1)" = "$2" ] || die "The copy on the phone is damaged. Nothing was changed; run install again."
	echo "Unpacking the image next to the running system..."
	rm -f "$images/.sable-new"
	zstd -q -d --sparse "$packed" -o "$images/.sable-new"
	sync
	[ "$(sha256sum <"$images/.sable-new" | cut -d' ' -f1)" = "$3" ] || die "The unpacked image is damaged. Nothing was changed; run install again."
	chmod 600 "$images/.sable-new"
	echo "$image" >>"$ours"
	mv "$images/.sable-new" "$images/$image"
	echo "Taking over Wi-Fi, Bluetooth and phone settings, and adding the start entry..."
	if ! arm || ! ls "$entries/marathon-q25-b-${image%.ext4}"+*.conf >/dev/null 2>&1; then
		rm -f "$images/$image"
		die "The start entry could not be made, so the phone still starts the system it has now."
	fi
	# Its name in the start menu.
	[ "$remount" = 0 ] || mount -o remount,rw "$esp"
	version=${image##*_}
	sed -i "s/^title .*/title SableOS ${names##*_} (${version%.ext4})/" "$entries/marathon-q25-b-${image%.ext4}"+*.conf
	sync
	[ "$remount" = 0 ] || mount -o remount,ro "$esp"
	sync
}

# Back to the newest system that is not SableOS.
uninstall() {
	[ -f "$ours" ] || die "SableOS was not installed on this phone. Nothing was changed."
	back=
	for entry in "$entries"/*.conf; do
		image=$(root_of "$entry")
		if [ -z "$image" ] || [ ! -f "$images/$image" ] || is_ours "$image"; then continue; fi
		# An entry of its own rather than the updater's copy, which it may replace.
		case ${entry##*/} in marathon-q25-a-*) [ -z "$back" ] || continue ;; esac
		back=${entry##*/}
	done
	[ -n "$back" ] || die "There is no Marathon system left on the phone to go back to. Nothing was changed."
	[ "$remount" = 0 ] || mount -o remount,rw "$esp"
	awk -v d="$back" '$1 == "default" { print "default " d; next } { print }' "$esp/loader/loader.conf" >"$esp/loader/loader.new"
	grep -qx "default $back" "$esp/loader/loader.new" || die "loader.conf has no default line. Nothing was changed."
	sync
	mv "$esp/loader/loader.new" "$esp/loader/loader.conf"
	for entry in "$entries"/*.conf; do
		image=$(root_of "$entry")
		if [ -z "$image" ] || ! is_ours "$image"; then continue; fi
		rm -f "$entry" "$esp/loader/loader.conf.before-${image%.ext4}"
		rm -rf "$esp/q25-boot/${image%.ext4}"
	done
	sync
	[ "$remount" = 0 ] || mount -o remount,ro "$esp"
	# The updater would try them again. A running one goes when the phone restarts.
	while read -r image; do [ -z "$image" ] || rm -f "$images/$image"; done <"$ours"
	rm -f "$ours"
	sync
}

case ${1:-} in
install)
	install "$2" "$3" "$4"
	echo "SableOS is installed. The phone restarts into it now."
	;;
uninstall)
	uninstall
	echo "The phone restarts into Marathon now."
	;;
*) die "usage: install.sh install IMAGE ZST_SHA256 EXT4_SHA256 | uninstall" ;;
esac
[ -z "${SABLE_NO_RESTART:-}" ] || exit 0
# In a moment, so that the PC sees this end well before its connection goes.
systemd-run --quiet --on-active=3 systemctl reboot || systemctl reboot
