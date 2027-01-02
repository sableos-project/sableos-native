# SH-N6 — Sable Health 1.0.0

Import of standalone PR #5 merge `fe3b230c1891cc262ef0172b768abdb1a0c28b1c`
(qualified tree `83230b5f87e9aeab64e1134bf62f155fab62af27`) into
`sableos-project/sableos-native/apps/sablehealth`. SH-N5-R2 product behavior is
retained: Graph/Text, sleep-stage chronology when reported, shared foreground
refresh, compact dashboard, 7/30/90-day trends, source attribution and explicit
missing readings. No Today/Yesterday sync buttons, new data scope, health
persistence or wearable pairing. The read-only Google Health source remains the
only provider.

## Build and acceptance

- Native apps CMake builds the executable and installs the desktop entry and
  icon. Both the Alpine shell APK and Q25/Titan 2 system-image path include it.
- Root native CTest registers the existing C++, Qt, Python and Rust tests.
  The health-specific workflow retains pinned Qt and coverage/security checks.
- Install paths: `/usr/bin/sablehealth`, `/usr/share/applications/sablehealth.desktop`,
  `/usr/share/icons/hicolor/scalable/apps/sablehealth.svg`, and the Apache license
  under `/usr/share/licenses/sablehealth/LICENSE`. No test binaries,
  credentials or companion services in production.
- First qualify the exact integrated ARM64 build and private synthetic QA on
  Titan 2; then independently qualify the staged real-account preview. An
  owner-approved full native image/package build and launcher-driven device
  acceptance are separate gates. No automatic flashing.
- Prior standalone N5-R2 synthetic evidence: 149 PNG frames, 91 required routes,
  40 Wayland receipts, 3 activated cases; 169 ms engine, 665 ms for 50 navigation
  operations, 118 ms synthetic refresh, 244724 KiB peak. Hosted PR #5 checks
  succeeded. None of those qualify these new installed bytes.
- Preserve the standalone repository as historical qualification. A new native
  Sonar binding must be reviewed separately; do not reuse the old project key
  or token or claim native Sonar analysis from PR #5.

## Mainline handoff (2026-12-30)

The owner built integrated commit `bfbd3754a911211a5436a46a7e26987006563356`
(tree `84f250cc6cc52bba3aea30aa1b758b5574c8d117`) on ai-g732 with Qt 6.12.1.
The staged ARM64 build and Titan 2 synthetic QA passed: 149 PNG frames, 91
required routes, 40 Wayland capture receipts and three foreground cases;
engine 140 ms, 50 navigations 643 ms, refresh 116 ms, peak 246988 KiB.
Same-boot synthetic check passed. The owner confirmed live functionality.
For final mainline publication, standardize cardio fitness to mL/kg/min
for daily values and Trends/History. This unit is unchanged in magnitude
for US display; there is no provider conversion or precision change.
Regression checks cover the daily value, range unit, plotted value and
missing-day gap. New-head build, synthetic evidence and CI remain required.

Status: **original integrated stage and live preview accepted; final-head
qualification, hosted CI, full image and installed-device acceptance pending**.
Earlier reboot cause is unresolved. Owner alone merges and deploys.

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

### Native desktop metadata

Sable Health is a native desktop executable, not a Marathon in-process QML
runner module. Its source development metadata is named
`development-manifest.json` and declares `native-desktop` launch mode.
Development archives retain `manifest.json` as a compatibility filename;
this is not an installed Marathon runner manifest. The desktop entry remains
the launcher contract. Empty `testedOn` declarations do not assert Marathon
runner qualification; native device evidence is tracked independently.

The R4 dedicated Health quality jobs passed. Root native CI identified the
runner-manifest mismatch and an independent Pilot notification-test timeout;
all native hosted checks must still pass before merge. This metadata correction
does not change runtime or production install files.
