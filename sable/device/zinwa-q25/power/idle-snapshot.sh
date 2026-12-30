#!/bin/sh
# One read-only endpoint. Run as the phone user (PipeWire and its bus live there).
# No background sampling, debugfs mounts, installs, power setting or network changes.
export LC_ALL=C
echo '=== SableOS Q25 idle snapshot v1 ==='
metric() {
    printf 'metric.%s=%s\n' "$1" "$2"
}
read_metric() {
    key=$1
    file=$2
    [ -r "$file" ] || return 0
    val=$(cat "$file" 2>/dev/null) || return 0
    val=$(printf '%s' "$val" | tr '\n' ' ')
    [ -n "$val" ] && metric "$key" "$val"
    return 0
}
metric epoch "$(date +%s)"
read_metric uptime /proc/uptime
read_metric boot_id /proc/sys/kernel/random/boot_id
metric kernel "$(uname -r)"
for key in IMAGE_ID IMAGE_VERSION SABLE_COMMIT SABLE_Q25_BASE; do
    val=$(sed -n "s/^$key=//p" /usr/lib/os-release 2>/dev/null | tr -d '"')
    [ -n "$val" ] && metric "$key" "$val"
done

echo '=== Battery and charger ==='
for dev in /sys/class/power_supply/*; do
    [ -d "$dev" ] || continue
    name=${dev##*/}
    for key in type status online capacity voltage_now current_now current_avg charge_now charge_counter charge_full charge_full_design energy_now energy_full power_now temp; do
        read_metric "supply.$name.$key" "$dev/$key"
    done
done

echo '=== CPU idle, CPU frequency and display ==='
read_metric mem_sleep /sys/power/mem_sleep
read_metric wakeup_count /sys/power/wakeup_count
for key in success fail; do
    read_metric "suspend.$key" "/sys/power/suspend_stats/$key"
done
for state in /sys/devices/system/cpu/cpu[0-9]*/cpuidle/state[0-9]*; do
    [ -d "$state" ] || continue
    cpu=${state%/cpuidle/*}
    cpu=${cpu##*/}
    slot=${state##*/}
    for key in name time usage disable; do
        read_metric "idle.$cpu.$slot.$key" "$state/$key"
    done
done
for policy in /sys/devices/system/cpu/cpufreq/policy*; do
    [ -d "$policy" ] || continue
    name=${policy##*/}
    for key in scaling_driver scaling_governor scaling_min_freq scaling_max_freq scaling_cur_freq; do
        read_metric "freq.$name.$key" "$policy/$key"
    done
    if [ -r "$policy/stats/time_in_state" ]; then
        awk -v name="$name" 'NF == 2 {printf "metric.freq.%s.khz_%s=%s\n", name, $1, $2}' "$policy/stats/time_in_state"
    fi
done
for dev in /sys/class/backlight/* /sys/class/devfreq/*; do
    [ -d "$dev" ] || continue
    name=${dev##*/}
    for key in brightness actual_brightness max_brightness bl_power governor cur_freq; do
        read_metric "device.$name.$key" "$dev/$key"
    done
done
grep -E '^cpu([0-9]+)? ' /proc/stat 2>/dev/null

echo '=== Network and IPv6 multicast counters (no addresses) ==='
for iface in /sys/class/net/*; do
    [ -d "$iface" ] || continue
    name=${iface##*/}
    for key in rx_packets tx_packets rx_bytes tx_bytes multicast; do
        read_metric "net.$name.$key" "$iface/statistics/$key"
    done
done
for file in /proc/net/snmp6 /proc/net/dev_snmp6/*; do
    [ -r "$file" ] || continue
    name=${file##*/}
    awk -v name="$name" '$1 ~ /^(Icmp6.*(GroupMemb|MLD)|Ip6(In|Out)McastPkts)/ && NF == 2 {printf "metric.ipv6.%s.%s=%s\n", name, $1, $2}' "$file"
done

echo '=== Wakeup counters exposed to the phone user ==='
for dev in /sys/class/wakeup/wakeup*; do
    [ -d "$dev" ] || continue
    name=${dev##*/}
    for key in name active_count event_count wakeup_count total_time_ms prevent_suspend_time_ms; do
        read_metric "wake.$name.$key" "$dev/$key"
    done
done
for file in /sys/kernel/debug/q25_lpm_stats /sys/kernel/debug/wakeup_sources; do
    if [ -r "$file" ]; then
        echo "--- $file"
        cat "$file" 2>/dev/null
    else
        echo "Unavailable to phone user: $file"
    fi
done

echo '=== Current audio and inhibitors (endpoint only) ==='
if command -v busctl >/dev/null 2>&1; then
    # No auto-start of an absent audio service during diagnostics.
    if busctl --user --auto-start=no get-property org.marathonos.Audio /org/marathonos/Audio org.marathonos.Audio1 PlaybackActive 2>/dev/null; then
        :
    else
        echo 'PlaybackActive unavailable (older image or inactive service)'
    fi
fi
if command -v pactl >/dev/null 2>&1; then
    pactl list sink-inputs 2>/dev/null |
        awk '/^Sink Input #[0-9]+/ {n++} /Corked: no/ {active++} END {printf "audio sink inputs: %d; uncorked: %d (includes role loopbacks)\n", n, active}'
fi
if command -v systemd-inhibit >/dev/null 2>&1; then
    systemd-inhibit --list --no-pager 2>/dev/null
fi
echo '=== Process CPU names and times (no command arguments) ==='
ps -eo pid,comm,time 2>/dev/null || echo 'Process CPU listing unavailable'
echo '=== snapshot complete ==='
