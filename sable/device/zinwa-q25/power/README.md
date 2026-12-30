# Q25 idle qualification

Use this on the known-good R3 image and the PWR-D01 image with the same
location, network connections, battery range, application state, and display
off. No continuous SSH connection or polling is required.

From the build machine:

    P=sable/device/zinwa-q25/power
    PHONE=192.168.69.160
    LABEL=q25-r3-clean-01
    bash "$P/capture-idle.sh" start "$LABEL" "$PHONE"
    # Lock the unplugged phone, do not use or charge it for 60+ minutes.
    bash "$P/capture-idle.sh" end "$LABEL" "$PHONE"
    python3 "$P/compare-idle.py" "$HOME/q25-power-logs/$LABEL/start.log" "$HOME/q25-power-logs/$LABEL/end.log"

Choose a new label per repetition or boot. Capturing the endpoints briefly
wakes the phone and creates a transient SSH inhibitor. The logs stay on the
build machine, not in /tmp on the phone. The comparison rejects reboot,
changed image, short intervals, invalid/missing gauge data, or endpoint
charging; it cannot detect unobserved charging or intermittent user activity.
Repeat at least twice under matched conditions. Use gauge charge or energy
delta, not instantaneous current, to compare drain.

For a privileged follow-up *outside* the matched interval, inspect only
already exposed counters (no debugfs mount or setting changes):

    ssh -t user@"$PHONE" '$(command -v sudo || command -v doas) sh -c "for f in /sys/kernel/debug/q25_lpm_stats /sys/kernel/debug/wakeup_sources; do if [ -r \$f ]; then echo \$f; cat \$f; fi; done"'

IPv6 MLD queries and Wi-Fi wakeup counters are correlation evidence; Android
gen4m wakelock patches are not automatically applicable to the native Q25
kernel. No IPv6, network, charging, CPU governor, suspend or backlight policy
is changed. The shell uses Doze, so a zero suspend count isn't a failure.
