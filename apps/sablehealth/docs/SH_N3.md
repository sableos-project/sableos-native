# SH-N3 — familiar Sable Health UI and automated native review

Version 0.6.0, exact baseline PR #3 merge `c81731f39f6a46a763ec5f2c2b8de8c37a857b5d`, tree `02f3a5a991762fb74854e7835de3403606015a75`. Owner-approved design, not a qualified release. Independent native repository only. No PR or CI until the owner validates the ZIP on ai-g732 and Titan 2.

## UI and provider behavior

| Area | Contract |
|---|---|
| Dashboard | Two hero cards, wide Sleep stages, compact fourth; four distinct saved slots; Graph/Text for Steps and Sleep stages. No history card. Actual daily step progress only when a goal is selected (Android's 0/2k/4k/6k/8k/10k/12k/15k choices). |
| Sleep | Main duration/stages/schedule/respiratory record, real chronological strip and transition lanes where stages are present; Timeline/Donut/Stacked and Text; individual period journal (24 per page), exact record choices. Individual records do not inherit primary metrics; when only totals exist, show those as totals. |
| Move, Vitals, Trends | Existing real daily metrics and supported history, US distance. Trends Graph/Text and History entry; no new unsupported health metrics. |
| History | 7/30/90-day existing windows, up to 365 days back; Graph/Text, explicit dates, units, null gaps and multiple variations. |
| Sources | Sole Connect/Retry, Sync now and confirmed Disconnect actions. No duplicate Today/Yesterday controls. Automatic restoration and refresh remain. |
| Refresh | View date is independent of connection controls. At the top of each data viewport, pull past the threshold and release; R is the non-touch equivalent. Both use the existing busy/connected-guarded reader. Date/window change remains an automatic read. |
| Settings | Saved light/dark/system, layout/presentation, daily goal, Methods & Sources and Help; 48 logical-unit controls, popup-first Back. |

Google Health's [sleep stage schema](https://developers.google.com/health/reference/rest/v4/users.dataTypes.dataPoints) includes start/end timestamp and offset plus a type. Physical instants define elapsed geometry including DST; labels use provider civil time. Sort intervals; reject overlap, invalid/missing times, out-of-session intervals and excessively large lists. Unreported gaps stay blank/explicit in distribution; ASLEEP/RESTLESS and unfamiliar classifications are not misrepresented as Deep/REM. Short-awakening/out-of-bed arrays are not mixed in or double-counted. No estimation from totals; missing chronology may differ by provider. Sleep efficiency from Android was reviewed; time-in-bed semantics are not established by the current Google read, so no invented efficiency or proprietary readiness score is introduced. No intraday steps are requested; a no-goal daily Steps widget is text-only. Neither requires a new connection.

No offline cache, bridge, wearable integration or new scope. A failed same-day read can retain only previously valid primary timeline marked stale; date switch, deny/disconnect clears it. A new successful totals-only response replaces old chronology. Privacy and source matching are unchanged.

## Android test reuse

Reference: [Android tests](https://github.com/aimindseye/sablehealth/tree/main/tests), [Android testing methodology](https://github.com/aimindseye/sablehealth/blob/main/docs/ANDROID_TESTING_METHODOLOGY.md), Android M21NativeViewportTest and M21RenderedFrame under app/src/androidTest. Reviewed nine Python test files: ci_change_scope, m1a_contracts, m1b0_preflight, mobsf_policy, new_code_coverage, release_script, release_verifier, sai1_dispatch, titan2_screenshot. APK/Gradle/MobSF/ADB scripts cannot be executed against an Alpine Qt program. Reuse the exact-identity, viewport, input, stable-frame, privacy and evidence contracts, not Android task/driver assumptions.

| Android coverage | Native automated mapping |
|---|---|
| Logical square/tall, dark/light, stable rendered frames | Existing QtTest suite (411x411, 549x549, 432x960) extended with repeat frame equality and all-screen routes. |
| Dashboard graph/text and configuration, missing data | Existing layout/appearance/focus/empty tests; new goal progression and no guessed graph, chronology graph/text and selection tests. |
| Sleep stage timeline, efficiency, separate records | New provider/parser validation including DST, malformed/overlap/gap, raw-record isolation; native stage graph modes and journal. Efficiency deliberately unavailable without validated time-in-bed. |
| Sources and Settings; keyboard and Back | Existing connector/client and selector tests; one refresh target, explicit disconnected states, confirmation and keyboard route. |
| Titan 2 screenshot helper | Same native test-only QML is cross-compiled and launched on Titan 2: isolated offscreen QtTest suite with synthetic data, then Wayland rendered screen route. Captures app frames only, not system screenshots or live account screens. |
| Release/security/static/coverage/CI | Existing native Git/Python/Rust/Qt/Sonar pipeline retained, no lowered gates. |

A separate native QA binary uses actual application QML and fake account/reader, not production demo data. The target SDK also stages model, Google reader and history tests outside usr/bin. Owner launcher checks exact SDK, source, archive, target hardware and existing host key. Tests use isolated HOME/config and disabled real D-Bus; screenshots contain invented records. Wayland render checks are not a physical finger test nor proof of visual parity; manual review of dozens of screens isn't required. Real API, keyring and user touch remain owner-only.

## R3 credential compatibility correction

R2 exact owner build and all eight synthetic groups succeeded with 116 validated frames and 24 Wayland receipts. Live preview showed saved connection unavailable. The owner diagnostic then confirmed a single unlocked item, successful OpenSession/GetSecret, matching session, empty parameters and bounded nonempty value; MIME classification was TEXT_PLAIN rather than application/json. R3 narrowly accepts plain-text UTF-8 JSON envelopes while preserving the existing account validation, keyring-only storage, scopes and writes. No device-specific branch, migration, credential deletion or new consent is prescribed. Genuine invalid or revoked authorization still follows the existing account policy.

R3 stages the existing native-account and credential-store regression executables in the developer archive. Credential-store tests use a private D-Bus session and a synthetic service; account tests use fake network replies. The existing eight target QA groups must pass again for the new source. Source identity, exact prior evidence and SDK compatibility are checked before build; actual R3 execution and hosted CI are pending. No live screenshots are exported.

## R4 shared sync and live stability HOLD

Owner R3 build commit `8ff7cfd77b369fc629eb195747ce3d397704b1cc` passed all ten ARM64/Titan 2 synthetic groups and 116 frame checks (24 Wayland receipts); live restoration reached Sources. The owner then reported repeated per-screen/date refresh requirements and a full Titan 2 reboot while refreshing Vitals. A Sources photo shows Partial sync at 45 seconds and zero checked origin datasets. The R3 global 45-second ceiling could starve the eight later origin reads; the photo does not establish the network error, the exact number of attempted requests or the reboot cause. HistoryChart and the totals strip also lacked an observable record-data binding and progress ticks shared the data signal.

R4 keeps one generation-bound selected-date reader and two completed in-memory snapshots for the current Today/Yesterday dates. A first date visit automatically reads; returning to an already completed date immediately reuses its session snapshot, with its fetch time. Partial cached snapshots can display while a new date-selection read runs. Primary page navigation does not request Google; Sources Sync now and pull-to-refresh update the same selected date across all screens. No speculative prefetch of unselected dates; History loads a selected window only when active. Disconnect, account loss and process exit clear all transient snapshots; no on-disk health cache.

One overall read ceiling is 150 seconds, with bounded phases of up to 65 seconds (13 daily and two overview reads), 45 seconds (eight source lists) and 40 seconds (only the selected History window). The previous eight-second request ceiling is raised to twelve seconds. Three concurrent requests maximum, existing page/body/record bounds, no retry on general network/HTTP/rate-limit failure, and the absolute total/cancellation checks are preserved. The health transport opts into HTTPS/HTTP1 like the existing linked-identity workaround, without changing endpoints/scopes; whether HTTP2 was a cause is unproven. QtConcurrent publishes the daily/overview snapshot once before later phases, then its final snapshot, with late denial clearing all results. Later phase time is reserved even if early requests are slow; a phase time-limit result is not reused as if completed by the selected history window. Coverage counts and fixed error captions distinguish successful empty datasets from unresolved reads. This does not manufacture missing records or guarantee Google availability.

Stable data properties invalidate all metric cards, step goal, sleep stages and overview charts on replacement, not on elapsed-status ticks. Hidden charts and origin/journal delegates do not process unnecessary data. Synthetic regressions exercise shared same-date commits, automatic date switching and cache reuse, progress-only notifications, bounded phase rollover and late denial; the live-shaped navigation/refresh sequence is also executed on the actual Wayland compositor with no real account. These changes mitigate application-side churn but do not establish the kernel/compositor or hardware reboot cause. A separate read-only crash census reports only bounded signature counters and boot identity. No phone relaunch/reboot is performed by that collector.

**Owner acceptance remains HOLD** until R4 exact build and target tests pass, the reboot evidence is reviewed, and a controlled live session verifies source coverage and shared Today/Yesterday display without repeat manual syncs or a reboot. Do not repeat a reboot-triggering live action to obtain a screenshot. No PR/CI until owner acceptance.

## R4.3 temperature date-window correction

The owner R4.2.1 exact ARM64 build and all ten synthetic target groups passed with 116 frames, 59 route requirements, 24 real Wayland receipts and unchanged boot ID. A live Sources refresh then completed in three seconds with 12/13 daily and 7/8 origin categories checked. Both fixed diagnostics identified skin temperature variation and the record-date validation. The screenshot does not contain the returned date values or establish whether they were valid out-of-window dates or malformed/missing dates.

Google documents the daily sleep temperature date as a calendar date and the local wake-day range filter for daily sleep metrics. See [sleep metrics](https://developers.google.com/health/data-types/sleep), [skin temperature](https://developers.google.com/health/data-types/skin-temperature), and [list](https://developers.google.com/health/reference/rest/v4/users.dataTypes.dataPoints/list). R4.3 retains the exact same read-only requests and pagination/deadline limits. Only temperature accepts fully paginated responses containing extra well-formed dates: exclude out-of-window rows from daily values, origin counts and History, with fixed date-filtered warnings. Do not relabel any row, shift dates, mix baselines, average or infer a device. No matching date returned is an explicit missing result rather than a fabricated value or a claim that Google has no data. A malformed/missing date, invalid matching value, incomplete page or resource conflict continues to hold. All other metric date checks remain unchanged. Exact source-name and content matching is still necessary for origin attribution.

New provider, history, model and UI regressions cover matching and other-date rows, paginated replies, absent matches, malformed dates, conflict rejection, selected-day origin counts, session clearing and unchanged complete synthetic route gates. New native build/device test and live acceptance are pending; the earlier device reboot remains unattributed. No PR/CI yet.

## Owner gates

See ZIP instructions: apply exact patch in a fresh detached worktree, build with the existing pinned image, run native target QA and collect a synthetic-only archive, launch live preview. Hosted CI/quality/security gates remain after owner validation. If installed device Qt Test runtime is unavailable, report HOLD, do not install packages or claim the test passed. The existing preview remains test-only and temporary.

Minimal live checks once: reopening gets data without new browser (or reports genuine provider reauthorization); pull once on a live data page and compare status; verify one actual sleep timeline or explicit totals-only fallback; confirm Sources controls without disconnecting an otherwise good grant. Disconnect clearing is covered by isolated automated tests; if intentionally testing real Disconnect, expect new approval. No live account details, actual health values or screenshots should enter the returned evidence. No permanent installation, system update or compositor change.

## Closure — 2026-12-30

PR #4 merged after R4.3 owner physical acceptance (13/13 daily, 8/8 origins, shared screens, Today/Yesterday and pull-to-refresh) and all three exact PR checks green. Main merge `2722b2485957492c3a5b6b4328b2f104196350ef`. The earlier reboot cause remains unresolved; no multi-device or broad stability claim. Historical HOLD paragraphs above record prior attempts, not the accepted PR #4 disposition.
