#!/bin/sh
# Finds which of two settings lets SIM 2 onto LTE on the Titan 2, and whether
# SIM 1 stays on beside it. Runs on the phone, as root, after a fresh start.
# Everything it changes is gone after a restart, and it puts most back itself.
#
#   ssh -o UserKnownHostsFile=~/.ssh/known_hosts_titan2 root@172.16.42.1 sh -s < sim2-test.sh
rules=/run/udev/rules.d/90-sim2-test.rules

modem() {
    for i in $(mmcli -L | sed -n 's#.*/Modem/\([0-9]*\).*#\1#p'); do
        mmcli -m "$i" -K | grep -q "generic.device  *: $1\$" && echo "$i"
    done
}

state() { mmcli -m "$1" -K | sed -n 's/^modem.3gpp.registration-state  *: //p'; }

# Waits until SIM 2 is on a network, at most $1 seconds.
wait_for_two() {
    left=$1
    while [ "$left" -gt 0 ]; do
        case "$(state "$two")" in
        home | roaming*)
            echo "SIM 2 IS ON THE NETWORK: $(mmcli -m "$two" -K | grep access-tech | tr -s ' ' | tr '\n' ' ')"
            return 0
            ;;
        esac
        sleep 5
        left=$((left - 5))
    done
    echo "SIM 2: $(state "$two"); SIM 1: $(state "$one")"
    return 1
}

# ModemManager with the settings given for SIM 1's port and SIM 2's.
settings() {
    mkdir -p "${rules%/*}"
    {
        for s in ID_MM_MTK_CCCI_REG_CAUSE=1 ID_MM_MTK_CCCI_NW_DIAG=1 $1; do
            echo "SUBSYSTEM==\"wwan\", DRIVERS==\"mtk-ccci-md\", KERNEL==\"wwan*at0\", ENV{${s%%=*}}=\"${s#*=}\""
        done
        for s in $2; do
            echo "SUBSYSTEM==\"wwan\", DRIVERS==\"mtk-ccci-md\", KERNEL==\"wwan*mipc2\", ENV{${s%%=*}}=\"${s#*=}\""
        done
    } >"$rules"
    udevadm control --reload
    udevadm trigger -c change -s wwan
    udevadm settle
    systemctl restart ModemManager
    left=60
    while [ "$left" -gt 0 ]; do
        one=$(modem mtk-ccci) two=$(modem mtk-ccci-sim2)
        [ -n "$one" ] && [ -n "$two" ] && break
        sleep 2
        left=$((left - 2))
    done
    sleep 8
}

off_and_on() {
    mmcli -m "$two" -d >/dev/null
    mmcli -m "$two" --set-power-state-low >/dev/null
    sleep 3
    mmcli -m "$two" -e >/dev/null
}

try() {
    echo
    echo "=== $1"
    start=$(cut -d' ' -f1 /proc/uptime)
}

story() {
    journalctl -b -u ModemManager -o short-monotonic --no-pager |
        awk -F'[][]' -v s="$start" '$2 + 0 >= s + 0' |
        grep SIM2 | grep -E 'diag |URC|ERAT|CEER|initial attach|data allow|low power|radio on' |
        grep -v 'poll NW_GET_PS_CNF' |
        sed -E '/_IA_|BARRING/!s/; TLVs.*//; s/marathon.*rat-trace SIM2 mono [0-9.]+ boot [0-9.]+: //
            s/(cell|TAC) 0x[0-9A-Fa-f]+/\1 #/g; s/"[0-9A-Fa-f]{4,}"/"#"/g; s/[0-9]{9,}/#/g' |
        cut -c1-300 | tail -n 28
}

finish() {
    rm -f "$rules"
    udevadm control --reload
    udevadm trigger -c change -s wwan
    udevadm settle
    systemctl restart ModemManager
    echo
    echo "Done. Restart the phone to have the modem start afresh."
    exit
}

# What SIM 1 does now, and whether both can have data at once.
both() {
    echo "SIM 1: $(mmcli -m "$one" -K | sed -n 's/^modem.generic.state  *: //p')"
    net=$(mmcli -m "$one" -K | sed -n 's/^modem.generic.bearers.value\[1\]  *: //p')
    net=$(mmcli -b "$net" -K 2>/dev/null | sed -n 's/^bearer.status.interface  *: //p')
    ping -c 3 -W 3 -I "${net:-none}" 1.1.1.1 2>&1 | grep -E 'loss|bad|unknown|invalid'
    mmcli -m "$two" --simple-connect=apn=pwg
    echo "SIM 2: $(mmcli -m "$two" -K | sed -n 's/^modem.generic.state  *: //p')"
    ping -c 3 -W 3 -I "${net:-none}" 1.1.1.1 2>&1 | grep -E 'loss|bad|unknown|invalid'
    mmcli -m "$two" --simple-disconnect
}

try "1: the APN to join with, for SIM 2"
settings "" "ID_MM_MTK_CCCI_DATA_APN=pwg ID_MM_MTK_CCCI_IA_SIM2=1"
off_and_on
wait_for_two 100 && {
    both
    story
    finish
}
story

try "2: data allowed on SIM 2, no APN"
settings "ID_MM_MTK_CCCI_DATA_SIM=2" ""
off_and_on
wait_for_two 100 && both
story
finish
