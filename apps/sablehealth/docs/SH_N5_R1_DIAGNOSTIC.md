# SH-N5-R1 — staged live startup (diagnostic-only)

The exact SH-N5 ARM64 build and synthetic device evidence passed. The owner
reported a full Titan 2 reboot during the live session. The previous journal
ends around display wake and fingerprint activity, with no terminal panic,
OOM, or watchdog reset signature. The cause is unresolved.

The optional --staged-live flag does not alter normal launch. It suppresses
automatic saved-account restoration and all health reads until explicitly
enabled. Sources first offers Restore saved account, then Start sync once the
existing account is verified. Before approval, navigation, pull, keyboard and
timer-driven reads cannot start. No browser consent or Disconnect is offered
in diagnostic mode, and automatic failure cleanup retains saved credentials.
Normal verified refresh-token rotation may still update the existing keyring
entry. No credentials or health values are logged.

Fixed stage receipts identify GUI/QML/first-frame, restore/verified identity,
explicit sync permission, read start, provisional/final publication and
completed model update. A publication receipt does not prove actual screen
render completion, successful all-category coverage, or reboot causation.
The normal async provider and QML publication pipeline remains unchanged.

Keep Titan 2 awake and unlocked in the normal launcher before any launch.
Do not use fingerprint or power/lock gestures during the qualification.
If failure recurs, stop and collect boot evidence. Do not automatically retry.
This is not a release or a mitigation for a proven kernel bug.
