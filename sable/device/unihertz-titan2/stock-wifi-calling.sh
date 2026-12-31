#!/bin/bash
# Runs on the build machine: how the Titan 2's own Android does Wi-Fi calling,
# from the stock vendor partition in the phone's backup. It reads that file
# alone, needs no phone, and prints settings, none of them the owner's.
#
#   stock-wifi-calling.sh ~/titan2-backup     or its vendor_a.img
set -euo pipefail
image=${1:-$HOME/titan2-backup}
[ ! -d "$image" ] || image=$image/vendor_a.img
[ -f "$image" ] || { echo "There is no $image" >&2; exit 1; }
docker image inspect sable-titan2-image >/dev/null 2>&1 || { echo "Run titan2.sh image once first" >&2; exit 1; }
# shellcheck disable=SC2016 # for the container's shell to expand
docker run --rm -v "$(realpath "$image"):/vendor.img:ro" sable-titan2-image sh -euc '
    mkdir /tmp/v
    fsck.erofs --extract=/tmp/v /vendor.img >/dev/null 2>&1 || debugfs -R "rdump / /tmp/v" /vendor.img >/dev/null 2>&1
    cd /tmp/v
    echo "== Files"
    find . -type f | grep -iE "epdg|wod|ipsec|charon|strongswan|iwlan|wfc|wo_|n3iwf|starter|entitle" | xargs -r ls -l | awk "{print \$5, \$9}" | head -80
    echo "== Settings"
    find . -type f -size -400k | grep -iE "epdg|wod|ipsec|strongswan|iwlan|wfc|wo_|entitle" | grep -vE "\.(so|ko|odex|vdex|apk|jar)$|/bin/" | while read -r file; do
        grep -qI . "$file" || continue
        echo "-- $file ($(wc -l <"$file") lines)"
        if [ "$(wc -l <"$file")" -le 60 ]; then cut -c1-200 "$file"
        else grep -niE "3102[46]0|310.*(240|260)|t-?mobile|op08|default" -B2 -A12 "$file" | cut -c1-200 | head -120; fi
    done
    echo "== Properties"
    grep -rhsiE "epdg|wod|iwlan|wfc|persist.vendor.*(ims|vowifi)" --include="*.prop" --include="*.rc" . | sort -u | cut -c1-200 | head -60
    echo "== In the programs"
    find . -type f | grep -iE "/(bin|lib64)/.*(epdg|wod|charon|ipsec|iwlan|wo_|starter)" | while read -r file; do
        echo "-- $file"
        strings -n 6 "$file" | grep -iE "imei|nai\.|@|epdg|3gppnetwork|device_id|eap_only|eap-only|cp_|abort|op08|310|cert|idr|attr" | grep -vE "^_ZN|^_ZT" | sort -u | cut -c1-160 | head -120
    done
'
echo "== done"
