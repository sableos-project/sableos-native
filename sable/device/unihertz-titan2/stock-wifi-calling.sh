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
docker run --rm -v "$(realpath "$image"):/vendor.img:ro" -v "$(dirname "$(realpath "$0")")/stock-messages.py:/messages.py:ro" sable-titan2-image sh -euc '
    mkdir /tmp/v
    fsck.erofs --extract=/tmp/v /vendor.img >/dev/null 2>&1 || debugfs -R "rdump / /tmp/v" /vendor.img >/dev/null 2>&1
    cd /tmp/v
    # The modem does it here; Android only tells it of the Wi-Fi.
    python3 -I /messages.py /tmp/v
    echo "== the commands older modems take"
    strings -n 6 lib64/libmtk-ril.so | grep -E "^(AT)?\+?E(WIFI|WFC|IWL|EPDG|XFRM|IMSGEO|IMSCFG)|%s.*(wlan|ssid)" | awk "!seen[\$0]++" | head -60
'
echo "== done"
