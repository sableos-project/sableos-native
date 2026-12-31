# SH-N2.1 — Live Google Health and remembered connection

Version 0.4.1, continuing the unmerged SH-N2 branch from d00ae162c1d4f3e69487b966c22aab26ba5bf296. The owner accepted the prior Google integration observations, removed product Demo from scope and parked reboot investigation. This milestone does not claim to fix that reboot. The existing five-page/dashboard/history work remains in the same scoped draft PR. Android and OS repositories are read-only references.

## Product behavior

One explicit final approval requests offline access to the existing three Google Health read-only scopes. The verified refresh grant is stored in the system Secret Service keyring. Later starts/updates with the same application identity silently refresh access, verify the linked profile and read live records. Access renews before expiry while open. Only an explicit Connect action opens the browser. Temporary connection/keyring problems offer Retry connection. Google revocation, time-limited grants and External Testing refresh-token expiry can require a later explicit approval; this cannot be bypassed by the app.

The Desktop client already staged under the user's Documents/SableHealth directory is reused. Its contents are never requested again in chat or copied to the repository. Keyring absence/lock is a fixed error, with no plaintext fallback and no new installation. The owner runner checks keyring availability before the actual live preview. The Secret Service implementation follows the platform's existing DAV plain-session adapter over local D-Bus; platform keyring persistence/unlock must be verified on the actual device.

Demo controls, QML properties, model switching and six sample-bearing C ABI exports are removed. Synthetic values exist only in engineering fixtures. Today/Yesterday/Sync now appear on primary pages. The dashboard connects directly using an existing client, actual seven-day steps appear in the Steps Visual card, and sleep proportions distinguish awake/light/deep/REM. The manual activity-page heart-rate illustration is removed. Missing, stale, partial, source-unknown, sleep wake-date and provider UTC SpO2 semantics remain. No additional clinical score, guessed goal or sleep chronology is added.

## Persistence and cancellation

One keyring item has fixed non-personal application/purpose lookup attributes. Its JSON secret is limited to schema, client ID/secret, refresh token and the exact read-only scope set. Access tokens, linked-profile IDs, source names, readings and history are not persisted. The separate private atomic policy file contains only 1 or 0, not credentials. Secret Service calls have two-second deadlines and run on a serialized worker. Item lookup refuses duplicate or locked results; implicit prompts/collection creation are not used.

Save follows linked-profile verification. Rotation is saved before promotion; failed storage never reports a durable connection. Candidate/active token deadlines are separate. Generation invalidation ignores stale completions. Explicit Disconnect is queued after any pending save and disables automatic restoration before attempting keyring deletion. If deletion is locked, the opt-out remains and cleanup is visibly pending. Process exit ends memory state without forgetting the keyring grant.

## Qualification

Local Rust, Python/static and supplemental QML checks do not replace the production Qt build. Exact-head hosted CTest, actual coverage, Sonar, secret/dependency/license gates and artifact/source identity must pass. Credential-store tests use real D-Bus wire serialization against a synthetic service in a private session; account tests cover approval, reopening without browser, missing/locked/invalid credentials, transient network failure, revocation, rotation save failure and expiry. No real account or phone data is used by CI.

Owner review focuses on Google Health: one approval, real records, close/reopen without browser, rebuild/reopen without browser, date/sync/history/metric UI and explicit Disconnect. No manual Demo acceptance or reboot resolution is requested. Actual secure-store availability, ARM64 build and new-head phone behavior remain pending until observed. The owner alone launches/installs/merges; all source/CI qualifications must name their exact head.

References: [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app), [Google refresh-token expiration](https://developers.google.com/identity/protocols/oauth2#expiration), [Secret Service specification](https://specifications.freedesktop.org/secret-service/latest-single/).
