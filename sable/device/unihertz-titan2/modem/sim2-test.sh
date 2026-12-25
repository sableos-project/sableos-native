#!/bin/sh
# Finds what keeps SIM 2 off LTE on the Titan 2. Runs on the phone, as root.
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
        for s in ID_MM_MTK_CCCI_DATA_APN=fast.t-mobile.com $2; do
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

four_g() { mmcli -m "$1" --set-allowed-modes='2g|3g|4g' --set-preferred-mode=4g; }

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

settings "" ""
try "1: SIM 2 on 4G only"
four_g "$two"
off_and_on
wait_for_two 75 && { story; finish; }
story

try "2: both SIMs on 4G only"
four_g "$one"
sleep 5
off_and_on
wait_for_two 75 && { story; finish; }
story

try "3: SIM 2's APN also given for joining, and SIM 2 for data"
settings "ID_MM_MTK_CCCI_DATA_SIM=2" "ID_MM_MTK_CCCI_IA_SIM2=1"
four_g "$two"
off_and_on
wait_for_two 75 && { story; finish; }
story

try "4: the carrier's profile set as Android does"
settings "ID_MM_MTK_CCCI_RADIO_CONFIG=1 ID_MM_MTK_CCCI_PREFER_SBP=1" "ID_MM_MTK_CCCI_IA_SIM2=1"
four_g "$two"
off_and_on
wait_for_two 75 && { story; finish; }
story

try "5: SIM 2 alone, SIM 1's radio off"
mmcli -m "$one" -d >/dev/null
mmcli -m "$one" --set-power-state-low
off_and_on
wait_for_two 75
story
finish
