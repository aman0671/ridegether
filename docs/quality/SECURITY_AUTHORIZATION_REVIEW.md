# Security and Authorization Review

Date: 2026-12-06. Tasks: RG-021 and RG-022. Status: VERIFYING, not release approval. The frozen master plan remains authoritative; unexecuted device, hosted, and owner-decision gates remain open.

## Threat Boundaries

| Boundary | Assets and adversary | Reviewed control |
|---|---|---|
| Phone/car runtime | Auth tokens, identity, pending operations, precise route/location state; untrusted exported-component callers or car hosts | Dart-owned auth/session authority, bounded native commands, release car-host allowlist, non-exported alert receivers/service, explicit backup and transfer exclusions |
| Edge API | Cross-user/ride access, leader-only mutations, operation replay, account/ride deletion | Verified bearer user, membership/leader checks, stable operation identities, server-owned route versions, explicit rate limits |
| Postgres | Direct client/RPC bypass, private operation/proposal/cleanup records | RLS and revoked client grants on protected application tables; inventory-driven denial tests for all privileged RPC signatures, empty search paths, and service-role-only proposal/mutation boundary |
| Storage/Realtime | Foreign avatar objects and ride topics | Canonical per-user avatar path and active same-ride membership; role-switched pgTAP checks cover owner, member, unrelated member, and ended ride |
| Google services | Client/server credential misuse and billable abuse | Separate API-restricted server key, Android package/certificate restrictions, browser referrer restrictions, quotas/budget evidence; remaining registration and cost decisions below |
| Website/policy | Misleading privacy claims and privileged client secrets | No service-role key in browser source; explicit self-service deletion confirmation; corrected disclosure of account/ride identifiers in security records |

## Findings and Disposition

| Finding | Disposition | Evidence |
|---|---|---|
| Android defaults allowed session/ride data backup | Fixed in source: cloud backup disabled; Android 12+ cloud/device-transfer exclusions cover all credential/device storage domains | Native regression, generated release manifest, release lint |
| Reset-progress trigger retained PUBLIC execute | Fixed through `20261206000000_privileged_rpc_execution.sql`, applied only locally; trigger-only grant was unnecessary, not a demonstrated direct reset exploit | 97 catalog-driven pgTAP assertions; all 254 database assertions pass |
| Privacy source called retained audit records non-personal despite identifiers | Corrected local source; deployment and effective-date/legal review remain explicitly gated | New policy regression; all 40 website tests pass |
| Guava 33.3.1-android: GHSA-xxph-c9ww-hj94 | Resolved Android graph upgraded to 33.7.2-android; no advisory remains | OSV resolved-graph query; native compile/tests/lint |
| protobuf-javalite 3.22.3: GHSA-735f-pc8j-v9w8 | Resolved graph upgraded to 3.25.8; no advisory remains | OSV resolved-graph query; native compile/tests/lint |
| auth-js 2.65.0: GHSA-8r88-6cj9-9fh5 | Server SDK pinned to Supabase JS 2.50.0, resolving auth-js 2.70.0 | Entrypoint type check, OSV query, Edge regressions |
| ws 8.21.3: GHSA-37g9-w4hg-h9qr | Refreshed server graph resolves ws 8.23.1 | OSV query of the actual server graph |
| Live backend test harness had no remote-target guard and omitted Create UUID | Loopback-only validation added; malformed/remote targets rejected before authentication; stable UUID and opt-in attack checks added | Five unsafe configuration rejections and valid loopback acceptance; live attack evidence recorded separately |

## Evidence

### Planned Stop Boundary

The local planned-stop migration adds service-only, RLS-protected lifecycle history and bounded metadata validation. Regression tests reproduced explicit-null category/type acceptance in SQL; present fields now require string types, matching Edge validation. Resume remains leader-authorized and requires every current member plus the server departure deadline. Early dwell failure rolls back both advancement and the success journal; successful replay does not advance again. Replacing a route cancels unfinished old-version stops, and ride deletion cascades history cleanup. New progress notifications use the existing member-inbox fanout, not shared-topic broadcasting. Google per-leg durations are revalidated server-side and persisted as bounded cumulative ETA seconds; the ETA approval wrapper applies them only after the original proposal route-match check succeeds, and exact approval replay does not rewrite a route. Along Route proposal plans are bounded and included in exact retry identity. Car active edits carry only action, index, version and bounded plan fields; Dart owns coordinates and provider selections.

Native plan commands carry only bounded category/dwell/notes and rendered index/version; Dart retains place identity, coordinates and route selections. Phone/car controls do not replace server authorization or time enforcement. The latest aggregate local runner passed with 536 Flutter tests, 170 Edge tests, 362 database assertions, Android unit/release lint, 40 website tests and clean analysis/style/whitespace. Focused lifecycle/proposal assertions cover readiness, ETA accumulation, dwell, rollback, replay, type validation, cancellation and cleanup. The matching local debug APK installed on the S23 using the existing restricted test certificate; build credentials stayed in process memory. No consent, production rollout or credential restriction was changed. Physical DHU arrival/resume, late-join/reconnect, concurrent membership/time/route changes, and retention/upgrade/load review remain open; this is not release approval.

### Persistent Connection Repair

An isolated test on 2026-12-06 confirmed that a departed rider's already-open shared-topic WebSocket still received a newly published position payload even after the HTTP state API returned `not_a_member`. Fresh join-denial tests and the client's five-minute resubscription timer did not prevent this leak. Only synthetic data was used; production was not probed.

The forward migration `20261206010000_recipient_realtime_delivery.sql` and matching client now use server-owned `ride:<rideId>:member:<memberId>:live` inboxes. Current members are selected separately for every location, event, acknowledgement, and membership publication. Clients publish locations through the existing authenticated API and cannot insert raw Realtime broadcasts or execute the private fanout helper. SELECT binds both the requested topic and the actual row topic. Ride deletion removes stored inbox payload copies.

The controlled live regression now passes: authorized publisher and pre-leave receiver delivery succeed, but the same departed inbox receives no post-leave position in the bounded observation window. The database regressions also pass for cross-inbox read denial, client write/fanout denial, current-member selection, and ride-end payload cleanup. The complete local gate runner passes with 160 Edge tests, 269 database assertions across nine files, full Flutter analysis/tests, Android unit/release lint, and 40 website tests. A matching local-only debug APK was built and installed on the S23; navigation consent was not accepted. Audit rides, users, and avatar objects were independently verified absent and the temporary server was stopped.

This is a delivery protocol change, not a production rollout. Before deployment, coordinate the new client and migration, drain or disconnect legacy shared-topic sessions, and validate reconnect/upgrade behavior. Do not restore shared-topic publishing as a fallback. Position publishing now uses the API at the existing 2.5-second broadcast cadence plus the existing 12-second snapshot cadence, approximately 29 calls per minute per publisher before retries; server fanout scales with current member count. Recheck rate-limit headroom, latency, load, CPU/power, and quotas before release. This evidence does not establish every concurrent revocation/token-refresh or signed-URL case.

- Redacted Gitleaks: 130 reachable commits and 563 tracked/non-ignored source files, zero findings. Ignored credentials/build output were not copied into the scan staging directory.
- OSV: Dart/package lockfiles had no findings; the final actual graphs of 185 Android Maven modules and 15 Edge npm packages had no advisories after repairs. This is a point-in-time dependency check, not proof of all SDK internals or future advisories.
- Android: unit tests, release lint, and generated release backup attributes passed. The matching debug APK now includes the backup/dependency and recipient-delivery repairs and is installed on the S23; actual consent/guidance/device/vehicle gates remain open.
- Edge: 160 security, lifecycle, route, identity-cleanup, integrity, and log tests passed; actual entrypoint type-check and style gates passed.
- Local Postgres: the latest eleven-file suite passed 315 assertions, including proposal identity/target/leader/expiry/replay/cleanup, waiting revision, privileged RPC inventory, and recipient-inbox regressions.
- Live loopback clients: owner Create recovery, foreign operation replay denial, leader/member boundaries, departure/rejoin, ten protected-table reads, canonical avatar owner/shared/foreign read and write behavior, and private Realtime member/outsider/departed/rejoined joins passed. Storage's HTTP 400 with explicit internal 404 was correctly classified as a concealed foreign-object denial, not a success. The harness uses tokens only in memory.
- Cleanup independently verified: zero audit rides, identities, and avatar objects. The temporary Edge server was stopped.
- The latest aggregate local gate runner exited 0 across Flutter analysis/tests, Deno checks and 163 tests, 315 pgTAP assertions, Android unit/release lint, 40 website tests, and whitespace. Proposal/security/delivery/waiting-revision migrations and tests and the Edge entrypoint are included in repeatable gates. Waiting/proposal confirmation persists freshly verified provider candidates rather than trusting expired client tokens. Actual local proposal tests denied member approval, applied one leader-authorized version, and safely replayed submission/approval; fixture cleanup was verified. Full device, race, token, pagination/load, and rollout review remains required.
- Website: 40 tests passed. Corrected policy is source-only and has not been deployed.
- Bounded current app logs: 750 lines, zero fatal, JWT-like, or Google-key-like markers. No raw private logs were included in evidence.

## Owner Decisions and Release Gates

All unresolved items below are owned by the developer and their existing RG owner; the risk decision is to hold production/sign-off until resolved, not silently accept the risk.

- RG-010: classify the additional production Android certificate registrations; do not remove unknown fingerprints blindly. Review the retained browser key before changing its API/referrer restrictions.
- RG-010/RG-021: decide and validate abuse limits for the SOS route-summary provider path. Existing cache and normal-client intervals do not prove a hostile client cannot incur cost.
- RG-021/RG-028: confirm provider log-retention settings, review the policy/effective date, and explicitly approve any website deployment. Account identifiers in audit logs are not anonymous data.
- RG-022: the isolated already-open departed-socket case is now verified after the recipient-inbox repair. Complete token-refresh/concurrent-revocation behavior, signed-URL lifetimes, every direct write/delete/RPC/channel variant, and active-route/event races. Coordinate legacy-session disconnection and client/backend upgrade validation; the full matrix is not complete.
- RG-006/RG-032: phone navigation consent, physical QR scanning, actual guidance, recovery/driving-state, and release-installed vehicle validation remain unverified.
- macOS/Xcode, store publication, hosted backend changes, billing, ads, and other deferred/approval-gated work are not made complete by this review.

## Credential Disposition

No key value, bearer token, signing password, or private log is recorded here. Source/history scans did not establish a credential exposure requiring automatic rotation. On confirmed exposure, rotate the backend web-services key and any exposed service-role/signing material through their approved administration paths. Android keys remain package/certificate-restricted; classify certificate ownership before removal. Keep the browser key pending its explicit disposition decision. Temporary scan fixtures were isolated outside Git; no production credential or restriction was changed by this review.