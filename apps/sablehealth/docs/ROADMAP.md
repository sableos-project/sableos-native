# Release roadmap

| Milestone | Version | Scope |
|---|---|---|
| SH-N0 | 0.1.0 | Foundation, test-only UI and quality gates; no real health data |
| SH-N1 | 0.2.0 | Official read-only Google Health authorization, API capability proof, live summary |
| SH-N1.1 | 0.2.1 | Automatic Google-reported record origins, separate sleep records and daily-sync regression |
| SH-N2 | 0.4.1 | History, full familiar UI and verified provider metrics |
| SH-N2.1 | 0.4.1 | Live-only UI, system-keyring refresh grant and silent reconnection |
| SH-N3 | 0.6.0 | Android-informed UI, single refresh, sleep chronology, automated screen QA |
| SH-N4 | 0.8.0 | Transparent source-aware analytics; no unsupported/proprietary scores |
| SH-N5 | 0.9.0 | Consolidated SH-N4 analytics, corrected daily/range navigation and presentation, native cross-build, performance, accessibility, device regression and security |
| SH-N6 | 1.0.0 | Pinned native OS integration and owner acceptance |

Sibling repositories unchanged; do not reopen prior Android M8-G technical acceptance or reinterpret its owner closure as full qualification. Only official Google Health read scopes planned. No Gadgetbridge, direct ring/watch data, Health Connect, Android app or cloud service. Each milestone has independent source identity, CI, local test and device gates; an unexecuted test is not PASS.

## Current delivery state
SH-N1.1 (0.2.1) merged through PR #2, head `102b3eed64de0736ffb6390990462e1290838d6e`, main merge `d60323eaffa19e80151b01d1f1399563c26d2248`. Hosted native/security checks passed. Owner Titan 2 acceptance includes successful Google connection and populated views, separate sleep/origin records, Sync now twice, Today → Yesterday → Today, Demo hiding origins, and Disconnect clearing live values/origins. This is owner runtime evidence, not a binary attestation, provider completeness guarantee or other-device qualification.

SH-N2 (0.4.1) device acceptance is on HOLD after an owner-reported full reboot; the cause remains unresolved. A separately qualified closed-reply read correction does not establish reboot recovery. The owner has parked reboot resolution and authorized a live-only follow-up with remembered sign-in; no reboot-fix or stability claim is made.

SH-N2 candidate scope: bounded 7/30/90-day history, saved non-health dashboard/theme choices, supported visual styles, ordering, Help and explicit provider availability. [SH-N2 scope and acceptance](SH_N2.md) defines its independent gates. Pixel-identical Android art, OS-shared controls, background sync, encrypted health storage, analytics and multi-phone qualification are not implied by this candidate.

PR #3 is merged at c81731f39f6a46a763ec5f2c2b8de8c37a857b5d. SH-N3 is the owner-approved UI/UX milestone; offline storage and recovery are deferred pending a separate design and security review. No new health persistence is included. ZIP-first: owner builds and physically validates before a PR/CI.

Owner direction: Google integration has passed the requested live checks. Remove product Demo and park reboot resolution. SH-N2.1 adds remembered consent and focused live displays; its new storage/refresh paths require independent qualification. No repeat manual Demo acceptance is requested.


SH-N3 (0.6.0) merged in PR #4 at `2722b2485957492c3a5b6b4328b2f104196350ef`, following owner Titan 2 acceptance of 13/13 daily and 8/8 origins, shared Today/Yesterday navigation and pull-to-refresh. All three PR checks passed. Earlier reboot cause remains unresolved. SH-N4 (0.8.0) is the next ZIP-first candidate; see [methods and acceptance](SH_N4.md). No OS or companion changes.

SH-N4 built on ai-g732 and passed Titan 2 synthetic foreground QA after runner R2, but owner reported missing/obscured Graph/Text and duplicated daily controls. No N4 publication. Owner directed consolidation into SH-N5 on the same merged PR #4 base. SH-N5 is the final standalone candidate; SH-N6 will be a separately approved integration into SableOS-native after owner live acceptance and green CI.

SH-N5-R2 includes compact Graph/Text, graph-first display, missing-day overview plots, and elimination of daily day selectors. The owner's live-reboot observation remains unresolved; final standalone publication and SH-N6 OS integration remain on HOLD.

SH-N5 (0.9.0) closed with owner acceptance and PR #5 merged at `fe3b230c1891cc262ef0172b768abdb1a0c28b1c`; the latest native, dependency/security and SonarCloud checks passed. SH-N6 (1.0.0) integrated ARM64 build, synthetic QA and owner Titan 2 live preview passed. Final unit-label correction, exact-head QA and native CI are the mainline handoff; see [scope and gates](SH_N6.md). The prior reboot remains an unresolved OS/device observation. No claim of Q25, Pixel or installed native image qualification follows from the standalone Titan 2 preview.
