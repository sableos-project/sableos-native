#!/bin/sh
# Puts Google's Android Auto stub into SYSTEM as a privileged Android app, for
# an image whose owner asked for it (q25-shell.sh android-auto on). It does
# nothing itself: the full app installs over it, from Aurora Store, and keeps
# its rights, which an app installed alone never gets. The stub is Google's,
# so it is downloaded from the NikGapps add-on and checked, not kept here.
#
#   add.sh SYSTEM CACHE
set -eu
here=$(cd "$(dirname "$0")" && pwd)
system=$1 cache=$2
name=NikGapps-Addon-14-AndroidAuto-20240728-signed.zip
url=https://downloads.sourceforge.net/project/nikgapps/Releases/Android-14/28-Jul-2024/Addons/$name
zip_sum=0ad3113d1665a84060376879497803af6fa2f64ef82dc19a1c09f25fa9e6bcf6
apk_sum=d2e625c98e242edcdca8768730a9aab012a6cde89183ee6687f8b89c69809e09

matches() { [ -f "$1" ] && [ "$(sha256sum <"$1" | cut -d' ' -f1)" = "$2" ]; }

mkdir -p "$cache"
if ! matches "$cache/$name" $zip_sum; then
	echo "== Downloading Google's Android Auto stub (2.5 MB, once)"
	curl -fL --retry 5 -o "$cache/$name.part" "$url"
	matches "$cache/$name.part" $zip_sum || {
		rm -f "$cache/$name.part"
		echo "The Android Auto download is not the expected file and was removed." >&2
		exit 1
	}
	mv "$cache/$name.part" "$cache/$name"
fi
overlay=$system/usr/share/deckard/overlay/system
apk=$overlay/priv-app/SableAndroidAuto/SableAndroidAuto.apk
mkdir -p "${apk%/*}" "$overlay/etc/permissions"
python3 -I - "$cache/$name" "$apk" <<'EOF'
import io
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as addon:
    inner = io.BytesIO(addon.read("AppSet/AndroidAuto/AndroidAuto.zip"))
with zipfile.ZipFile(inner) as parts, open(sys.argv[2], "wb") as apk:
    apk.write(parts.read("___priv-app___AndroidAutoStubPrebuilt/AndroidAutoStubPrebuilt.apk"))
EOF
matches "$apk" $apk_sum || { echo "The Android Auto stub is not the expected file." >&2; exit 1; }
install -m 644 "$here/privapp-permissions-sable-android-auto.xml" "$overlay/etc/permissions/"
echo "== Android Auto's stub is in the image"
