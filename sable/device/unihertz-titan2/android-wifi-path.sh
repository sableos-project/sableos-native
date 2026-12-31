#!/bin/bash
# Runs on the build machine, with the Titan 2 in its own Android on USB and in
# a call over Wi-Fi: which way the modem's packets take. It counts what each
# network interface carries for 15 seconds, and reads from the phone's backup
# what sets that way up. It changes nothing; addresses are left out.
#
#   android-wifi-path.sh [~/titan2-backup]
set -euo pipefail
image=${1:-$HOME/titan2-backup}/vendor_a.img
[ "$(adb get-state 2>/dev/null)" = device ] || { echo "No phone in Android on USB, or it has not allowed this computer" >&2; exit 1; }
hide() { # addresses: IPv6 to its first group, IPv4 whole, hardware ones whole
    sed -E 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/<mac>/g; s/([0-9a-fA-F]{1,4}):[0-9a-fA-F:]*:[0-9a-fA-F]*/\1:<ip6>/g; s/([0-9]+)\.[0-9]+\.[0-9]+\.[0-9]+/\1.<ip>/g'
}
count() { adb shell 'cat /proc/net/dev /proc/net/snmp /proc/net/snmp6; true' | awk '/:/ && NF > 10 || /^(Ip6|Udp6)/'; }
echo "== Counting for 15 seconds; keep the call going" >&2
one=$(count); sleep 15; two=$(count)
echo "== Packets in 15 seconds: interface, received, sent"
paste -d'|' <(awk '$1 ~ /:$/ && $1 !~ /^(Ip|Icmp|Tcp|Udp)/ {print $1, $3, $11}' <<<"$one") <(awk '$1 ~ /:$/ && $1 !~ /^(Ip|Icmp|Tcp|Udp)/ {print $1, $3, $11}' <<<"$two") |
    awk -F'[| ]' '$2 != $5 || $3 != $6 {print $4, $5 - $2, $6 - $3}'
echo "== Forwarded"
paste -d' ' <(grep -E "^Ip6(OutForw|InRec|OutReq)|^Ip:" <<<"$one") <(grep -E "^Ip6(OutForw|InRec|OutReq)|^Ip:" <<<"$two") || true
echo "== Interfaces, rules and routes"
adb shell 'ip addr; echo "-- rules"; ip rule; echo "-- rules 6"; ip -6 rule; echo "-- routes"; ip route show table all; echo "-- routes 6"; ip -6 route show table all; echo "-- forwarding"; cat /proc/sys/net/ipv4/ip_forward /proc/sys/net/ipv6/conf/all/forwarding; echo "-- raw"; cat /proc/net/raw /proc/net/raw6; true' 2>&1 | hide
adb shell getprop | grep -iE 'wfc|iwlan|epdg|ccmni|mddp|netdagent|ipsec' | hide || true
echo "== What sets it up"
if [ -f "$image" ]; then
    # shellcheck disable=SC2016 # for the container's shell to expand
    docker run --rm -v "$(realpath "$image"):/vendor.img:ro" sable-titan2-image sh -euc '
        mkdir /tmp/v
        fsck.erofs --extract=/tmp/v /vendor.img >/dev/null 2>&1 || debugfs -R "rdump / /tmp/v" /vendor.img >/dev/null 2>&1
        cd /tmp/v
        for file in $(find . -type f \( -name "*netdagent*" -o -name "*ipsec_mon*" -o -name "*netagent*" -o -name "*wfca*" -o -name "*epdg*" \)); do
            echo "-- $file"
            case $file in
            *.rc | *.xml | *.conf) grep -v "^ *#" "$file" ;;
            *) strings -n 5 "$file" | c++filt | grep -vE "^(_ZN|std::|android::|vtable|typeinfo|guard)|GLIBC|\.cpp:" | awk "!seen[\$0]++" ;;
            esac | cut -c1-200 | head -170
        done
        echo "-- interfaces named in the libraries for the modem"
        strings -n 5 lib64/libmtk-ril.so lib64/libmtkmipc-ril.so lib64/libmtkrilutils.so | grep -iE "ccmni|cc3mni|ccemni|wlan|iptables|ip6tables|ndc |xfrm|netdagent|NetAgent.*(ifst|mtu|route)" | awk "!seen[\$0]++" | cut -c1-200 | head -120
    '
else
    echo "There is no $image"
fi
echo "== done"
