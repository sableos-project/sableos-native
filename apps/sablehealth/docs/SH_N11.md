# SH-N1.1 — Google-reported origins and daily sync

Version 0.2.1, continuing the independent SH-N1 draft PR. The owner observed Google connection and completed sync on Titan 2 after delivery of 17a92df0174a on 2026-12-28. That observation covers the prior recovery run, not this revision, continuous stability, exact wearable identity or complete upstream parity.

## Product behavior

One Connect action, Today/Yesterday and Sync now remain. Sources automatically shows Google-reported upload platforms and optional device display names, the categories found and record counts. Sleep lists individual records with duration/schedule where present. It never sums concurrent source records or uses them to overwrite Google's combined summary. Counts are not device counts. Missing metadata is Origin not reported; HEALTH_KIT means Apple Health and FITBIT means Fitbit. A provider display name is not independent device attestation.

Most reconciled summaries omit provenance. A summary gets an origin only when its reconciled dataPointName exactly matches a validated raw record name and the entire measurement-group content is equal. Same value, time or source label is insufficient. Combined rollups stay all sources; unsupported/multiple scalar selection remains unchanged. Sleep primary stages/schedule inherit only the matched primary record's origin. Metadata availability does not establish full source parity.

## Acquisition and limits

The 13 category reads and two history-range reads run first. Eight raw data-point list queries follow through the same verified-HTTPS transport, same three read-only scopes, at most three in flight, eight seconds per request and 45 seconds total across both phases. No background bridge, dynamic record-URL fetch, additional scopes, device-specific branches, persistent cache, telemetry or source settings. Raw sleep listing omits dataSourceFamily because this filter is unsupported for sleep; the default read is all available sources.

Each category is atomic, bounded to eight pages, 200 records and 512 KiB combined JSON, with the same reply-size ceiling. Exact duplicate named records count once; conflicting named duplicates invalidate that category. Unnamed records are not deduplicated by value/time. Names do not become URLs. Up to 16 origin groups and eight individual sleep records are shown with explicit omitted counts. Optional origin errors are partial; successful combined metrics remain valid. Any 401/403 clears all measurements and origins through the existing access-change policy.

Source labels use fixed Rust vocabulary plus optional validated displayName (80 characters, no controls, PlainText). Client/account IDs and raw response/record names never enter QML or diagnostics. Same-day stale readings preserve their original origin; the current origins list is never passed off as a retained complete snapshot. Date changes, disconnect, denial and exit clear origin state. Refresh at a different current date clears the previous summary before dispatch.

## Official contract reviewed

- [DataPoint and optional DataSource](https://developers.google.com/health/reference/rest/v4/users.dataTypes.dataPoints)
- [ReconciledDataPoint and dataPointName](https://developers.google.com/health/reference/rest/v4/users.dataTypes.dataPoints/reconcile)
- [Read-only data-point lists](https://developers.google.com/health/reference/rest/v4/users.dataTypes.dataPoints/list)
- [Supported family/date filters](https://developers.google.com/health/filters)

## Qualification boundaries

Local static/Python/Rust checks and native/tool availability are recorded in the consolidated package. Hosted CI must pass native compilation, QML lint, CTest, genuine Rust/C++/Python coverage, Sonar, secret/dependency/license checks on the exact head. No gate or exclusion is relaxed. Host artifacts are x86_64 evidence; ai-g732 builds the aarch64 Alpine/musl phone bundle using the existing pinned SDK. Owner physical acceptance of this head remains pending even after CI passes. The package records actual run IDs and coverage outside the source commit.

Synthetic regressions cover exact matches versus value/time coincidences, unknown/future metadata, private/oversized/control/markup names, category atomicity, named/unnamed duplicates, per-source sleep separation, record/output/page limits, shared timeout and denial, refresh snapshot replacement, stale origins, date clearing, Demo isolation and literal wrapped Light/Dark UI at 411×411, 549×549 and 432×960.

## Owner review and rollback

Use the single consolidated runner from the Mac; it reuses the existing ai-g732 source/output paths, immutable SDK and staged client. Close the prior temporary preview first. Inspect Sources and Sleep; repeat Sync now twice and Today → Yesterday → Today. Compare private provider observations for the same wake date without sharing raw data. A platform/name may remain unknown if Google does not return it; that is not a reason to infer hardware. Then confirm Disconnect clears values/origins. No app or OS install is performed. Close the preview and rerun the retained 17a92df0174a runner to return to the prior independent build. Owner alone merges; both Android repositories and SableOS-native stay unchanged.
