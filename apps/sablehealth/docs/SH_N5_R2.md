# SH-N5-R2 — compact Android-aligned Graph/Text correction

Base is the exact PR #4 merge. Retain the SH-N5 and R1 staged startup
diagnostic source, with no assertion of R1 physical qualification. The
owner's video confirmed selected Graph with daily tiles and no visible
chart, oversized presentation and day selectors, and a Trends viewport
dominated by controls. R5.1 Android contract requires the four configurable
daily widgets (two hero, wide Sleep, compact fourth) and no Dashboard
history. It preserves 48-unit touch targets.

- Remove Today/Yesterday from all native routes. Keep the model's internal
  selected-date safeguards; the UI stays on current-day daily data.
  Trends retains 7/30/90-day independent history and Explore earlier dates.
- Present Graph/Text beside the route heading, compact in width with
  48-unit minimum activation targets. Remove idle repeated refresh copy;
  keep actual status, busy/gesture cues, pull and keyboard R.
- Dashboard retains steps/heart/stage/HRV slot defaults and preferences.
  The actual sleep visual precedes long text. Steps requires a configured
  goal and valid reading; explicit absence caption instead of guessed
  progress. Text mode retains metrics without visual marks.
- Sleep places reported chronology first, then alternate chart and record
  choices, daily summary and stage journal. Totals without intervals are
  explicitly proportions; no invented stage timeline or missing interval.
- Move/Vitals show the seven-day plot before long detail cards; Trends/
  History share compact periods and metric controls with plot first.
  Available numeric history remains visible when one or more days are
  missing. Missing positions stay gaps, a genuine zero is a real reading,
  lines break across gaps, no cross-date reassignment. Error/denial,
  dates, retention and bounded read behavior remain unchanged. All-missing
  responses show an unavailable caption. No additional provider requests.
- Tests assert absence of day controls, actual visible chart geometry,
  pointer/keyboard switching, painted gap behavior, zero preservation and
  provider date positioning. Existing three synthetic Wayland foreground
  cases, required frames, performance and boot gates remain mandatory.

The prior device reboot remains a HOLD for live release, not diagnosed by
UI changes. R1's opt-in staged preview remains the only live preview path
in this package. No OS changes, credential reset, installation, PR or CI
publication. After native build and synthetic QA, use staged live preview
only while the phone is already stable and awake. Stop on instability.
No actual health data or live screenshots are collected in the runner.

Author static checks and package tests are distinct from the user's native
Qt/Docker build and actual Titan 2 acceptance. No standalone qualification
or OS integration is declared until exact candidate acceptance and green CI.
