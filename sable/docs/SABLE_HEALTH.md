# Sable Health 1.0.0 — native integration

Sable Health reads Google Health only. Wearable data may originate in Fitbit
or Apple Health as reported by Google; the app does not pair with a watch,
infer a device model, write health records or depend on the Android bridge.
The app contains no demo health records. Open Sources to connect, restore,
sync or disconnect. Pull to refresh a data screen; dashboard Graph/Text and
the reported sleep timeline remain available. Trends uses 7/30/90-day ranges.
Today can be incomplete; date-filtered results exclude out-of-day records.
Cardio fitness (VO₂ max) uses mL/kg/min in daily and historical views,
including US settings; values are not rescaled.

## Account and privacy
Google account authorization uses the system browser, the existing read-only
scope set, and the system Secret Service keyring. The official desktop OAuth
client must be configured by its owner; no credentials are bundled. Only
non-health preferences are stored outside the keyring, records are in memory,
and no background service or external analytics runs. The app is not a
clinical tool. Native desktop execution is not the Marathon AppRunner sandbox.

## Build and install
The source lives in [apps/sablehealth](../../apps/sablehealth). The app
integrates with the normal apps CMake project, the shell APK and the shared
Q25/Titan 2 system stage; `SABLEHEALTH_ONLY=ON` is only for narrow qualification.
The installed executable is `/usr/bin/sablehealth`, discovered by
`/usr/share/applications/sablehealth.desktop` and its hicolor icon. The Apache
license is installed under `/usr/share/licenses/sablehealth/`. The
development manifest and synthetic QA executables are not installed. Native
root CTest and the dedicated health workflow retain the standalone tests.
Existing OS CI is not weakened. Native Sonar binding requires a separate
repository-specific configuration decision; the standalone Sonar result is
retained as historical evidence, not native-tree coverage.

## Qualification and rollback
Standalone PR #5 was merged, with green hosted checks and owner live
acceptance. SH-N6 integrated ARM64 compile, Titan 2 synthetic foreground QA
and owner staged live preview passed for the original candidate. Final
unit-label correction requires exact-head QA and CI. Full system image/package
build and installed launcher-driven acceptance are separate gates. Keep
the phone awake; never capture live health data. On instability stop and
collect the fixed read-only reboot census. Prior reboot cause remains
unresolved. Do not flash or update without owner approval; retain the prior
working image and the normal OS rollback mechanism. Titan 2 standalone
acceptance is not proof of Q25, Pixel 7, or installed system acceptance.
See [SH-N6 detailed gates](../../apps/sablehealth/docs/SH_N6.md).
