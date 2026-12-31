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
development manifest and synthetic QA executables are not installed.
Sable Health is a native desktop executable, not a Marathon in-process QML
runner module. Its source development metadata is named
`development-manifest.json` and declares `native-desktop` launch mode.
Development archives retain `manifest.json` as a compatibility filename;
this is not an installed Marathon runner manifest. The desktop entry remains
the launcher contract. Empty `testedOn` declarations do not assert Marathon
runner qualification; native device evidence is tracked independently.
Native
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

### Mainline warning and license policy

The locked Rust core is Apache-2.0; unused license allowances are errors and new
dependency licenses require review. Qt date interpretation preserves the provider's
wall-clock day and offset, using the supported UTC time-zone constructor. The app's
compiler and QML build/lint checks reject warnings; the host and CI use UTF-8. The
secret scan requires a complete Git object history and rejects scanner errors even
if the scanner reports zero findings. These gates are not a substitute for hosted
CI or installed-device qualification.

### PR 41 historical scan and formatting review

The complete Git history scan found two pre-existing false positives: a synthetic
log-redaction test value in the Wi-Fi calling tests and a QSettings key name
for pending credential removals in the DAV sync engine. The root Gitleaks
ignore file lists only their reviewed commit/file/rule/line fingerprints.
Neither is a live credential. Full-history scans, missing-object checks and
new findings remain mandatory. No history rewrite or global rule exemption.
The two published SH-N6 subjects are mapped to conventional release-note
entries by the existing git-cliff preprocessing mechanism. Native C++ and QML
formatting must pass the repository's unchanged format check. The final tree,
local native tests and hosted checks must be qualified before release.
