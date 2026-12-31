# Sable Health Native

Version 1.0.0 — SableOS Native mainline integration. Imported from the standalone PR #5 merge. The original SH-N6 integrated ARM64 stage and Titan 2 live preview passed; the final unit-label-only correction requires exact-head QA and CI. Full system-image and installed-device qualification remain separate. See [SH-N6](docs/SH_N6.md). The earlier reboot cause remains unresolved.

## Connect once, then reopen

Open Sable Health → Sources → Connect Google Health. If the existing Desktop client file is staged under Documents/SableHealth/google-health-desktop.json it is reused; otherwise Sources provides the existing inline client-file setup. Approve the same three read-only scopes once in the system browser. No embedded login, new account, wearable pairing or second bridge is required.

The verified refresh credential is kept in the system Secret Service keyring. Reopening the app silently obtains a fresh access token, rechecks the linked Google Health profile and loads live records. Access tokens renew before expiry while the app is open. The browser is opened only by an explicit Connect action. Locked/unavailable keyrings and temporary network failures offer Retry connection without browser approval. There is no plaintext credential fallback. The developer --check-keyring command reports fixed availability only, without reading a credential.

Google can revoke or expire a refresh token. External OAuth projects in Testing generally receive seven-day refresh tokens for these scopes; the app cannot override Google's policy. A revoked grant is cleared and requires explicit approval again. The request is offline access, not a new health-data permission. Source: https://developers.google.com/identity/protocols/oauth2#expiration.

Disconnect clears current readings and disables automatic reconnection before removing the keyring item. A locked keyring can defer item cleanup; the local policy file contains only opt-in state. Closing/updating the app preserves the connection. Measurements, origins and history remain session-only; offline health storage remains a later milestone.

## Live displays

The product remains live-only. Tests use separate synthetic fixtures. Connect, Sync now and Disconnect (with confirmation) reside in Sources. Pull down at the top of Dashboard, Sleep, Move, Vitals, Trends or History; R uses the same guarded refresh. Dashboard, Sleep, Move and Vitals show the same current-day data without Today/Yesterday selectors. Trends has its own independent historical range. Dashboard keeps four saved widgets and per-widget settings; the compact Graph/Text control applies a style to all compatible dashboard widgets. Steps Graph uses actual daily steps and an optional goal (No goal by default). Sleep Graph uses provider-reported ordered stage periods; totals-only responses are explicitly not chronology. Full Sleep exposes Timeline, Donut, Stacked and Text, with a period journal and separate record choices. History remains outside Dashboard. Graph mode brings charts ahead of lengthy metric text; incomplete seven-day overviews retain observed days and show gaps, not zeros.

Missing readings stay missing. Source labels are Google's reported upload origins, not independently verified wearable identity. Unsupported scores are not fabricated. The manual heart-rate illustration has been removed from the live activity page. US units remain the default. No personal values, credentials, screenshots or provider names belong in public diagnostics.

## SH-N3 R3 keyring compatibility

Titan 2 returned a plain-text MIME classification for the existing JSON credential despite successful keyring lookup and retrieval. The reader accepts only JSON MIME or a bounded plain-text/UTF-8 MIME variant containing a JSON object. The credential schema, exact scope and linked-profile checks are unchanged; writes still use application/json. Closing or updating requires no manual keyring changes. R3 keyring compatibility was exercised by the owner in the subsequent SH-N3 acceptance.

## SH-N3 shared sync (merged baseline)

One selected-date sync fed all screens at the merged SH-N3 baseline, including the former Today/Yesterday controls. SH-N5-R2 removes the day controls; the current-day session remains shared. No screen requires a separate refresh. Daily/overview data appears before slower origin and optional history phases finish; Sources reports checked-category counts and fixed partial-read reasons. Owner validated single Sources sync, 13/13 daily and 8/8 origins, shared-date navigation and pull-to-refresh on Titan 2 before PR #4 merged. No broader device stability guarantee.

## SH-N4 analytics

History shows observed-day mean, minimum, maximum and exclusion counts for comparable daily quantities. Vitals and energy retain per-day readings without method-incompatible pooled statistics. Sleep shows reported stage coverage and, only for complete classified chronology, reported asleep/session (not in-bed efficiency). See [SH-N4 methods and qualification](docs/SH_N4.md).

## Development

Run bash tools/preflight.sh with the dependencies in ../../.github/workflows/sable-health.yml. Credential-store tests run against a synthetic Secret Service on a private D-Bus session, including real wire serialization and locked/error paths. Host tests and images are synthetic-only and are not physical acceptance. Secret Service calls run on a serialized worker, with bounded D-Bus deadlines; generation cancellation prevents old completions from reactivating a disconnected account.

## Where builds happen

Sable Health is a native desktop executable, not a Marathon in-process QML
runner module. Its source development metadata is named
`development-manifest.json` and declares `native-desktop` launch mode.
Development archives retain `manifest.json` as a compatibility filename;
this is not an installed Marathon runner manifest. The desktop entry remains
the launcher contract. Empty `testedOn` declarations do not assert Marathon
runner qualification; native device evidence is tracked independently.
GitHub Actions on Ubuntu 24.04 builds and tests the independent Linux x86_64 executable. The workflow stages a development bundle; it is not an ARM64 phone package. Local Linux can run the same CMake/preflight commands. A macOS Qt/Rust developer build is possible from this source but is not qualified by the Linux CI results.

On ai-g732, the SH-N6 ZIP runner resolves the existing local `sable-q25-shell:latest` tag once, checks immutable image and Qt 6.12.1 identities, and builds the native apps CMake Health target into a fresh ARM64 Alpine/musl development stage. The SDK is never pulled, rebuilt or retagged by the narrow QA runner. Earlier standalone Docker helper instructions remain historical, not the native image build.

The normal native APK and Q25/Titan 2 release-system builders include the app. The narrow qualification build does not invoke image/install/update commands. Full native image and installed launcher acceptance remain separate gates.

[SH-N5 qualification and scope](docs/SH_N5.md) · [SH-N3 scope and QA](docs/SH_N3.md) · [Architecture](docs/ARCHITECTURE.md) · [SH-N1 delivery and acceptance](docs/SH_N1.md) · [Security](SECURITY.md) · [Design](docs/DESIGN_CONTRACT.md)

The historical Android and standalone repositories remain separate; the native source is here after SH-N6 merge. Owner alone merges and installs. Apache-2.0.

## History and layout
Trends opens 7/30/90-day browsing for thirteen verified provider mappings, ending today. Explore earlier dates opens History; Previous day, Next day and Latest change only the range end date, up to 365 days back. Sleep uses the wake date; SpO₂ retains its provider UTC date. Select a point by touch or focused Left/Right/Home/End to read its date, value and availability. Missing days break the line; a real zero remains a reading. Multiple temperature variations stay text with no invented graph value. Valid skin-temperature records outside the selected date/window are excluded with an explicit diagnostic; no matching record returned is unavailable, not zero. The two familiar seven-day overview graphs remain in Move and Vitals. Trends/History use the selected metric and range; switching presentation does not issue a health read.

Settings offers four distinct dashboard widgets, Up/Down ordering, supported Graph/Text styles, Save/Cancel/Defaults, Methods & Sources, Help and an optional daily step goal. Theme, goal and saved layout survive restart in a private non-health preferences file. Dates, records and origins are not saved offline. Google refresh credentials live only in the system keyring. Sleep chronology is shown only when Google supplies valid individual intervals. Steps Graph never guesses a target or invents hourly data. Unsupported metrics show availability rather than a derived score.

Tab/Shift+Tab traverses controls; Space and Return/Enter activate them. Back/XF86Back, Alt+Left and Escape close a focused dropdown first. History returns to Trends; Help returns to its unsaved Settings draft. Primary pages return to Dashboard. At Dashboard the shell controls its root behavior.

SH-N1.1 owner acceptance covered repeated sync, date switching, Demo origin hiding and disconnect clearing on Titan 2. It does not establish SH-N2 phone acceptance, upstream completeness, exact hardware identity, cross-device readiness or native OS integration. This candidate remains independently built; final native installation is SH-N6.
