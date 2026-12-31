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
    # The modem does it here; Android only tells it of the Wi-Fi, so what counts
    # is which commands it sends, and what it does with the packets.
    wanted="EWIFI|EWFC|EWFI|EIWL|EWLAN|EPDG|ENATT|EIMSGEO|EIMSWIFI|EIMSCFG|EIMSVOWIFI|ERAT.*WIFI|WIFI_|IWLAN|EIPSPI|EWOBSSID|ccmni.?lan|ccmni%"
    echo "== Commands to the modem"
    find . -type f | grep -E "/(bin|lib64)/" | while read -r file; do
        found=$(strings -n 5 "$file" | grep -E "\+E|AT%|ccmni" | grep -iE "$wanted" | grep -vE "^_ZN|^_ZT" | sort -u | cut -c1-180 | head -90)
        [ -z "$found" ] || printf "%s\n" "-- $file" "$found"
    done
    echo "== Settings of the start"
    find . -type f | grep -E "\.(prop|rc)$" | while read -r file; do
        grep -hiE "epdg|iwlan|wfc|vowifi|ccmni|wfa|persist.vendor.*ims|netdag|mtk_wfc|md_wfc" "$file" || true
    done | sort -u | cut -c1-200 | head -80
    echo "== Who handles the packets"
    find . -type f | grep -iE "netdagent|wfo|wfc|wifiproxy|ccci|ipsec|imsd|volte|mdmi" | grep -vE "\.(ko|bin)$" | head -40
    find . -type f | grep -iE "/bin/.*(netdagent|wfo|wfc|wifiproxy|ccci)|lib.*(netdagent|wfo|wfc)" | while read -r file; do
        echo "-- $file"
        strings -n 6 "$file" | grep -iE "ccmni|iptables|ip rule|ip route|masq|snat|wlan|epdg|mangle" | grep -vE "^_ZN|^_ZT" | sort -u | cut -c1-200 | head -60
    done
'
echo "== done"
