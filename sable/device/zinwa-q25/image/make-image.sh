#!/bin/sh
# Makes the SableOS root image for the Q25 out of a Marathon release's: the
# same system, with the SableOS shell and settings in it. Runs in the build
# container, from q25-shell.sh; needs no root, as debugfs edits the image file.
# SYSTEM is a folder of files that go into the image as they lie in it.
#
#   make-image.sh BASE.ext4.zst SHELL SYSTEM QT_VERSION VERSION DPI COMMIT OUT_DIR
set -eu
here=$(cd "$(dirname "$0")" && pwd)
# What every phone's image gets, ../../common/image.
common=/common
base=$1 shell=$2 system=$3 qt=$4 version=$5 dpi=$6 commit=$7 out=$8
release=${SABLE_RELEASE:?the SableOS release, from sable/VERSION}
# IMAGE_ID, VARIANT_ID, VERSION_ID and IMAGE_VERSION of its os-release, below:
# Marathon's updater on the phone finds a system by them.
name=zinwa-q25_sableos_${release}_$version
root=$out/$name.ext4
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export DEBUGFS_PAGER=cat

die() { echo "make-image: $*" >&2; exit 1; }

# $1 out of the image, to $tmp/<its name>.
get() {
	debugfs -R "dump $1 $tmp/${1##*/}" "$root" 2>/dev/null
	[ -s "$tmp/${1##*/}" ] || die "the base image has no $1"
}

# File $1 into the image as $2 with mode $3, owned by root, and read back.
put() {
	debugfs -w -f - "$root" >/dev/null 2>"$tmp/err" <<-EOF
		rm $2
		write $1 $2
		set_inode_field $2 uid 0
		set_inode_field $2 gid 0
		set_inode_field $2 mode 0100$3
	EOF
	debugfs -R "dump $2 $tmp/check" "$root" 2>/dev/null
	cmp -s "$1" "$tmp/check" || { cat "$tmp/err" >&2; die "$2 did not go into the image"; }
	rm -f "$tmp/check"
	echo "   $2"
}

echo "== Unpacking the Marathon image"
zstd -q -d -f --sparse "$base" -o "$root"

debugfs -R 'ls -p /usr/lib' "$root" 2>/dev/null | grep -qF "/libQt6Qml.so.$qt/" ||
	die "the shell was built for Qt $qt, which the image does not have, so it would not start"

kernel=/usr/lib/modules/7.0.0-q25
# A matching release name/vermagic is not enough. Compare the rebuilt
# module's ELF layout against the actual r98 module in the pinned base.
get "$kernel/kernel/drivers/media/i2c/s5kjn1.ko.zst"
python3 "$here/backlight/verify-pwm.py" verify \
    "$here/backlight/sable-q25-backlight.ko" "$tmp/s5kjn1.ko.zst" \
    "$here/backlight/pwm-r98.json" || die "PWM module compatibility check failed"

echo "== Putting SableOS into it"
llvm-strip -o "$tmp/shell" "$shell"
put "$tmp/shell" /usr/bin/marathon-shell-bin 755

# The apps, their services and the added packages, file by file.
[ -x "$system/usr/bin/sablehealth" ] &&
    [ -s "$system/usr/share/applications/sablehealth.desktop" ] &&
    [ -s "$system/usr/share/icons/hicolor/scalable/apps/sablehealth.svg" ] &&
    [ -s "$system/usr/share/licenses/sablehealth/LICENSE" ] ||
    die "Sable Health executable, desktop entry, icon or license was not staged"
[ -f "$system/usr/bin/marathon-radiod" ] || die "Media was not built"
[ -x "$system/usr/bin/sable-maild" ] && [ "$(readlink "$system/usr/bin/marathon-maild")" = sable-maild ] &&
    grep -qx 'ExecStart=/usr/bin/sable-maild' "$system/usr/lib/systemd/user/marathon-maild.service" &&
    grep -qx 'Exec=/usr/bin/sable-maild' "$system/usr/share/dbus-1/services/org.marathonos.Mail.service" &&
    grep -q '"/usr/bin/sable-maild"' "$system/usr/share/marathon-shell/services/marathon-maild.service.json" ||
    die "Sable Mail executable and activation metadata must be updated together"
[ -s "$system/usr/bin/marathon-medialibd" ] && [ -f "$system/usr/share/marathon-apps/gallery/manifest.json" ] ||
    die "updated Gallery and media service were not built"
(cd "$system" && find . -mindepth 1 -type d | sort) | while read -r dir; do
	debugfs -R "stat ${dir#.}" "$root" 2>/dev/null | grep -q 'Type: directory' ||
		debugfs -w -R "mkdir ${dir#.}" "$root" >/dev/null 2>&1
done
(cd "$system" && find . -type f | sort) >"$tmp/files"
while read -r file; do
	mode=644 from=$system/${file#./}
	case $file in
	*/bin/* | */libexec/* | */lib/ssh/*) mode=755 ;;
	esac
	# Programs and libraries run wherever they lie; scripts stay as they are.
	if [ "$(head -c 4 "$from" | tail -c 3)" = ELF ]; then
		mode=755
		llvm-strip -o "$tmp/stripped" "$from"
		from=$tmp/stripped
	fi
	put "$from" "${file#.}" "$mode"
done <"$tmp/files"
(cd "$system" && find . -type l | sort) >"$tmp/links"
while read -r link; do
	target=$(readlink "$system/$link")
	debugfs -w -f - "$root" >/dev/null 2>&1 <<-EOF
		rm ${link#.}
		symlink ${link#.} $target
	EOF
	debugfs -R "stat ${link#.}" "$root" 2>/dev/null | grep -q 'Type: symlink' || die "${link#.} did not go into the image"
	echo "   ${link#.} -> $target"
done <"$tmp/links"

# debugfs leaves a folder's time as it was, and fontconfig then takes its old
# list for the folder's: every font added would be missing. All font folders get
# one time, and the list is made anew.
fonts=/usr/share/fonts
mkdir -p "$tmp/fonts/usr/share" "$tmp/fonts/etc/fonts" "$tmp/fonts/var/cache/fontconfig"
debugfs -R "rdump $fonts $tmp/fonts/usr/share" "$root" >/dev/null 2>&1
now=$(date -u +%Y%m%d%H%M%S)
(cd "$tmp/fonts" && find ".$fonts" -type d) >"$tmp/folders"
while read -r dir; do
	printf 'set_inode_field %s mtime %s\nset_inode_field %s mtime_extra 0\n' "${dir#.}" "$now" "${dir#.}"
	touch -d "$(echo "$now" | sed 's/\(....\)\(..\)\(..\)\(..\)\(..\)\(..\)/\1-\2-\3 \4:\5:\6 UTC/')" "$tmp/fonts/${dir#./}"
done <"$tmp/folders" >"$tmp/times"
debugfs -w -f "$tmp/times" "$root" >/dev/null 2>&1
cat >"$tmp/fonts/etc/fonts/fonts.conf" <<-EOF
	<?xml version="1.0"?>
	<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
	<fontconfig><dir>$fonts</dir><cachedir>/var/cache/fontconfig</cachedir></fontconfig>
EOF
fc-cache -s -f --sysroot "$tmp/fonts"
for list in "$tmp/fonts/var/cache/fontconfig"/*le64*; do
	grep -qa NotoSansGujarati-Regular "$list" && listed=yes
	put "$list" "/var/cache/fontconfig/${list##*/}" 644
done
[ "${listed:-}" = yes ] || die "the fonts of India are not in the list of fonts"

# The screen's DPI, for the shell and native apps.
for file in q25-shell-session.gpu q25-shell-session.software; do
	get "/usr/libexec/marathon/$file"
	sed -i "s/^export MARATHON_FORCE_DPI=.*/export MARATHON_FORCE_DPI=$dpi/" "$tmp/$file"
	grep -qx "export MARATHON_FORCE_DPI=$dpi" "$tmp/$file" || die "$file sets no DPI"
	put "$tmp/$file" "/usr/libexec/marathon/$file" 755
done

# Android: the same scale (its density is 120 units at scale 1, the shell's DPI
# 160), and its screen measured from the shell rather than pinned at 240 DPI.
get /usr/share/marathon/deckard.cfg
sed -i -E -e "s/^(ro\.sf\.lcd_density *= *).*/\1$((dpi * 3 / 4))/" \
	-e '/^persist\.deckard\.(width|height) *=/d' -e '/^# Android.s display is/d' "$tmp/deckard.cfg"
grep -q "^ro.sf.lcd_density = $((dpi * 3 / 4))\$" "$tmp/deckard.cfg" || die "deckard.cfg sets no density"
put "$tmp/deckard.cfg" /usr/share/marathon/deckard.cfg 644

# Sound: music at its own sample rate, and the best Bluetooth codec.
put "$common/sound/50-sable-rates.conf" /usr/share/pipewire/pipewire.conf.d/50-sable-rates.conf 644
for app in client pipewire-pulse; do
	debugfs -w -R "mkdir /usr/share/pipewire/$app.conf.d" "$root" >/dev/null 2>&1
	put "$common/sound/50-sable-resample.conf" "/usr/share/pipewire/$app.conf.d/50-sable-resample.conf" 644
done
put "$common/sound/64-sable-bluetooth.conf" /usr/share/wireplumber/wireplumber.conf.d/64-sable-bluetooth.conf 644

# The panel's supplies as this phone needs them (README.md). The base's
# file must be the one the change was made to.
dtb=/boot/dtbs/mediatek/mt8781-zinwa-q25.dtb
get $dtb
[ "$(sha256sum <"$tmp/${dtb##*/}" | cut -d' ' -f1)" = a14ccd1b43adc14ada25ec26321a8910e80ce4a1c846bee1c25e73ee5d40109f ] ||
	die "the base image's device tree is not 26122801's; make the screen change again for it"
[ "$(sha256sum <"$here/${dtb##*/}" | cut -d' ' -f1)" = 44713fe8e390c6ad1090fdc58e873cf2aaea83d8d37275a5ee64301ccc7fc943 ] ||
	die "the SableOS device tree does not match the reviewed 26122801 adaptation"
put "$here/${dtb##*/}" $dtb 644

# The startup screen: the SableOS shield in place of Marathon's mark. Plymouth
# starts in the initramfs, so its copy changes too: a second archive behind the
# first, whose files the kernel writes over the first's.
theme=/usr/share/plymouth/themes/marathon
get $theme/marathon.script
# Keep the exact upstream script, including all boot/charging/PIN callbacks.
# Replace the actual raster wordmark in both display scales (not Image.Text,
# which depends on fonts in early boot). Keep the existing SableOS shield.
[ "$(sha256sum <"$tmp/marathon.script" | cut -d' ' -f1)" = 2c332ca9edbe65aeee9fd23a015755cab0d017a2222f330e3f3c082cc01fd3a1 ] ||
    die "the base image's startup script is not the reviewed 26122801 version"
grep -qxF 'wordmark.image = Image("marathon-wordmark" + suffix + ".png");' "$tmp/marathon.script" ||
    die "the startup wordmark is not as expected"
mkdir -p "$tmp/early$theme"
cp "$common"/splash/*.png "$tmp/marathon.script" "$tmp/early$theme/"
cp "$here"/branding/*.png "$tmp/early$theme/"
for file in "$tmp/early$theme"/*; do
	put "$file" "$theme/${file##*/}" 644
done
get /boot/initramfs
zstd -q -dc "$tmp/initramfs" >"$tmp/initramfs.cpio"
chmod 644 "$tmp/early$theme"/*
# Save and verify the last archive, which overrides original early-boot files.
(cd "$tmp/early" && find . -type f | sort | cpio -o -H newc -R 0:0 2>/dev/null) >"$tmp/sable-brand.cpio"
cat "$tmp/sable-brand.cpio" >>"$tmp/initramfs.cpio"
zstd -q -19 -T0 -f "$tmp/initramfs.cpio" -o "$tmp/initramfs.new"
zstd -q -dc "$tmp/initramfs.new" | tail -c "$(wc -c <"$tmp/sable-brand.cpio")" >"$tmp/brand-check.cpio"
cmp -s "$tmp/sable-brand.cpio" "$tmp/brand-check.cpio" || die "early boot branding archive verification failed"
put "$tmp/initramfs.new" /boot/initramfs 644

# The screen's PWM backlight (backlight/), off until the owner tries it.
kernel=/usr/lib/modules/7.0.0-q25
debugfs -R "stat $kernel/extra" "$root" 2>/dev/null | grep -q 'Type: directory' ||
	die "the base image's kernel is not 7.0.0-q25; build the backlight module for it"
put "$here/backlight/sable-q25-backlight.ko" $kernel/extra/sable-q25-backlight.ko 644
put "$here/backlight/sable-q25-backlight" /usr/libexec/marathon/sable-q25-backlight 755
put "$here/backlight/sable-q25-backlight.service" /usr/lib/systemd/system/sable-q25-backlight.service 644
wants=/usr/lib/systemd/system/sysinit.target.wants/sable-q25-backlight.service
debugfs -w -R "symlink $wants ../sable-q25-backlight.service" "$root" >/dev/null 2>&1
debugfs -R "stat $wants" "$root" 2>/dev/null | grep -q 'Type: symlink' || die "the backlight service is not enabled"
# The shell keeps the brightness itself. systemd would restore a level saved on
# another scale: 20 of 20 is full, 20 of 2047 is black.
mask="/usr/lib/systemd/system/systemd-backlight@backlight:14013000.dsi.0.service"
debugfs -w -R "symlink $mask /dev/null" "$root" >/dev/null 2>&1
debugfs -R "stat $mask" "$root" 2>/dev/null | grep -q 'Type: symlink' || die "systemd still restores the brightness"

# No updates over the air: a system comes from a computer, with q25-shell.sh.
# Without a transfer file systemd-sysupdate has nothing to look for.
transfers=/usr/lib/sysupdate.d
debugfs -R "ls -p $transfers" "$root" 2>/dev/null | cut -d/ -f6 | grep '\.transfer$' >"$tmp/transfers" ||
	die "the update feed is not as expected"
while read -r transfer; do
	debugfs -w -R "rm $transfers/$transfer" "$root" >/dev/null 2>&1
done <"$tmp/transfers"
! debugfs -R "ls -p $transfers" "$root" 2>/dev/null | grep -q '\.transfer/' || die "the image still updates itself"

# What anyone who helps with the phone sees first.
get /usr/lib/os-release
sed -i -e '/^\(NAME\|PRETTY_NAME\|VERSION\|VERSION_ID\|VARIANT\|VARIANT_ID\|IMAGE_VERSION\)=/d' \
	-e '/^\(HOME_URL\|DOCUMENTATION_URL\|SUPPORT_URL\|BUG_REPORT_URL\)=/d' \
	-e "s/^\(CONFEXT_LEVEL\|SYSEXT_LEVEL\)=.*/\1=$version/" "$tmp/os-release"
cat >>"$tmp/os-release" <<-EOF
	NAME="SableOS Native"
	PRETTY_NAME="SableOS Native $release"
	VERSION="$release ($version)"
	VERSION_ID=$release
	VARIANT="SableOS"
	VARIANT_ID=sableos
	IMAGE_VERSION="$version"
	HOME_URL="https://github.com/sableos-project/sableos-native"
	BUG_REPORT_URL="https://github.com/sableos-project/sableos-native/issues"
	SABLE_COMMIT=$commit
SABLE_Q25_BASE=26122801
EOF
grep -qx 'IMAGE_ID="\{0,1\}zinwa-q25"\{0,1\}' "$tmp/os-release" || die "os-release is not as expected"
put "$tmp/os-release" /usr/lib/os-release 644

echo "== Checking the file system"
e2fsck -fn "$root" >"$tmp/fsck" 2>&1 || { cat "$tmp/fsck" >&2; die "the image is damaged"; }

echo "== Packing"
sha256sum <"$root" | cut -d' ' -f1 >"$out/$name.ext4.sha256"
zstd -q -T0 -10 -f "$root" -o "$root.zst"
rm -f "$root"
sha256sum <"$root.zst" | cut -d' ' -f1 >"$root.zst.sha256"
