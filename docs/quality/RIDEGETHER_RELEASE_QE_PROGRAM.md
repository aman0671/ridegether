# RideGether Release Quality-Engineering Program

**Owner task:** `RG-007`

**Baseline:** `feat/live-rider-markers` at `e2a4c6e27c820f97f858a6a3f6558ccf950cea57`

**Applies to:** every Android release candidate and, when available, the iOS release candidate

This program turns the critical-journey matrix in `docs/RIDEGETHER_MASTER_EXECUTION_PLAN.md` into repeatable evidence. A test is green only when its required automated layers pass and its required physical or service evidence is attached. Existing test files prove implementation contracts; they do not substitute for DHU, vehicle, road, lifecycle, store, or production evidence.

## Evidence and ownership

Feature tasks own fixes and focused regression evidence. `RG-033` owns the final signed-release-candidate matrix. Backend evidence is owned by `RG-030`; Play declarations and reviewer access by `RG-029`; vehicle evidence by `RG-032`; security evidence by `RG-021` and `RG-022`.

Store raw evidence outside Git under:

```text
artifacts/qe/<version>-<short-commit>/<RG-ID>/<case-id>/
```

Each case directory may contain sanitized logs, screenshots, video, traces, database counts, and a `result.md`. Large traces, credentials, tokens, exact private location history, signing material, and raw service responses remain outside Git. Record the evidence inventory using `docs/quality/RELEASE_EVIDENCE_INDEX_TEMPLATE.md`.

Required case metadata: case ID, task ID, date/time/time zone, tester, commit, app version, build mode and source, package/certificate reference, backend environment/version, device/OS/surface, rider roles, preconditions, steps, expected result, actual result, evidence paths, backend evidence, defect IDs, and disposition.

## Critical-journey traceability

| Case | Journey | Existing automated evidence | Required manual/integration evidence | Pass criterion | Owners / gap task |
|---|---|---|---|---|---|
| CJ-01 | Guest auth restore without silent identity replacement | `auth/auth_bootstrap_test.dart`, `core/runtime/ridegether_runtime_test.dart`, Android runtime recovery tests | Phone and car cold start, process kill, reboot, transient restore failure | Same user is restored; failure never silently creates a new guest | `RG-004`, `RG-033` |
| CJ-02 | Reviewer password sign-in and active-ride protection | `account/account_controller_test.dart`, `account/account_screen_test.dart` | Clean-install reviewer walkthrough without mailbox/OTP | Fixed credentials sign in; active ride is not transferred or destroyed | `RG-029`, `RG-033` |
| CJ-03 | Create with selected route and exact replay | `rides/ride_api_test.dart`, `ride_flow_widget_test.dart`, car prepared-operation tests, Edge contract tests, `car_operation_idempotency.sql` | Phone, DHU, isolated backend, process retry | One ride/member for one operation; retries return the same result | `RG-004` |
| CJ-04 | Join waiting ride and reuse membership | Ride API/session/widget tests, Edge contract tests, operation pgTAP | Two riders plus reconnect | One reactivated membership; both surfaces enter Waiting Room | `RG-004` |
| CJ-05 | Join already-active ride | `rides/late_join_routing_test.dart`, session/UI tests | Late join on second device and DHU | Member receives current active ride and route state | `RG-004` |
| CJ-06 | Leader Start and concurrent phone/car Start | Prepared coordinator tests, Edge contract tests, operation pgTAP | Concurrent phone/DHU action with backend counts | Exactly one waiting-to-active transition; both surfaces converge | `RG-004` |
| CJ-07 | Waiting room and role authority | Ride flow/session/UI tests, Edge authorization contracts | Leader/member phone and DHU matrix | Only leader starts/ends; member controls remain restricted | `RG-004`, `RG-022` |
| CJ-08 | Live rider location and stale/offline state | Group riding publisher/channel/state/overlay tests, RLS pgTAP | Multi-device network loss and recovery | Authorized current riders converge; stale/offline state is clear | `RG-009`, `RG-033` |
| CJ-09 | Route progress, reroute, traffic, forward rejoin | Navigation service/controller/rejoin/geometry tests | Controlled simulation and road runs on phone/DHU | Guidance remains safe and canonical behavior is documented | `RG-008`, `RG-011` |
| CJ-10 | Active-route replacement/version propagation | No completed implementation suite | Isolated concurrency, reconnect, phone/DHU after implementation | One monotonic authoritative route version wins | `RG-014`, `RG-015` |
| CJ-11 | Left-behind detection and recovery | No completed implementation suite | Synthetic and two-device field cases after implementation | Threshold/hysteresis avoids false alerts and clears on recovery | `RG-012` |
| CJ-12 | Regroup lifecycle | No completed implementation suite | Multi-rider phone/DHU lifecycle after implementation | Authorized request/response converges and clears at terminal state | `RG-013` |
| CJ-13 | Message display, replacement, and no replay | Ride alert coordinator/projection/integration tests, Android alert tests | Two riders, phone/tablet/DHU reconnect | One message for about five seconds; replacement restarts timer; no historical replay | `RG-003` |
| CJ-14 | SOS persistence and acknowledgement | Ride alert/event tests, Android reducer/cache/contract tests | Two riders, background/reconnect/DHU | SOS persists until designed terminal state and converges everywhere | `RG-003`, `RG-033` |
| CJ-15 | Leave/rejoin and identity continuity | Ride API/session/flow tests, Edge contracts | Guest and linked rider lifecycle | Leave preserves recoverable active-ride state; same identity rejoins once | `RG-033` |
| CJ-16 | End ride, cleanup, and no-ride return | Ride API/session tests, Edge cleanup tests, deletion pgTAP | Leader phone/DHU plus backend evidence | Ride-scoped state is removed and both surfaces return to canonical no-ride | `RG-004`, `RG-030` |
| CJ-17 | Account deletion and leader restriction | Account tests, Edge cleanup tests, deletion contract/pgTAP, website deletion tests | Disposable linked users in isolated environment | Member self-deletes; leader must end ride first; guest sees no account-deletion flow | `RG-021`, `RG-028`, `RG-033` |
| CJ-18 | Background-location disclosure and denial/retry | Disclosure and permission-service tests, Android production contracts | Fresh install, denial, retry, background run | Disclosure precedes system prompt; denial starts no tracking | `RG-029`, `RG-033` |
| CJ-19 | Process death, cold start, and reconnect | Runtime/bootstrap/prepared-store/channel tests, Android engine/recovery tests | Phone-first, car-only, OS kill, reboot, reconnect | One engine/bridge; auth before ride recovery; no stale ride or duplicate action | `RG-004`, `RG-033` |
| CJ-20 | Deep link cold/warm start and hostile input | Not implemented | Domain verification and device/browser matrix after implementation | Valid link reaches safe Join preview; hostile/invalid input fails safely | `RG-016` |

## Automated gates

Run from a clean canonical checkout with the release candidate's exact defines and toolchain:

1. `dart format --output=none --set-exit-if-changed lib test`
2. `flutter analyze`
3. `flutter test`
4. `android\gradlew.bat :app:testDebugUnitTest :app:lintRelease`
5. `deno fmt --check` and `deno lint` for `supabase/functions/ride-api-v2`
6. Full `ride-api-v2` Deno tests
7. Isolated `supabase db reset`, all pgTAP suites, and database lint
8. `node --test test/*.test.mjs` in `ridegether_site`
9. `git diff --check`
10. Redacted secret scans of the tracked tree, staged projection, and reachable history

Exact environment-specific commands belong in the release evidence index. Never paste secret values into commands recorded as evidence.

## Test environments and data

- **Unit/widget/native:** local canonical checkout; no real credentials.
- **Backend integration:** isolated local Supabase or an isolated development project containing the complete migration chain and current `ride-api-v2`.
- **DHU:** debug/test app pointed only at the isolated backend; Android head-unit server and port forwarding recorded.
- **Play/vehicle:** Play-installed signed candidate, production-compatible backend only after the approved backend rollout.
- **iOS:** macOS/Xcode environment when `RG-018` is unblocked.

Minimum identities: anonymous leader, anonymous member, linked email member, dedicated reviewer password account, and disposable deletion account. Minimum rides: waiting, active, ended, expired handoff, retryable operation, and stale local projection. Test records use synthetic names and the smallest location history needed.

## Device and lifecycle matrix

For every applicable critical case, record fresh install and upgrade; foreground/background/locked/process-killed/reboot; Wi-Fi/mobile transition, transient loss, latency, and reconnect; precise/background permission combinations; guest/linked/reviewer identities; leader/member and waiting/active/late-join states; phone/tablet/DHU/Play-installed vehicle. iOS cases are added when the iOS foundation exists.

## Defect severity and release policy

| Severity | Definition | Release treatment |
|---|---|---|
| S0 | Credential or precise-location exposure, cross-ride authorization bypass, destructive corruption, safety-critical SOS failure | Stop testing and release; contain and rotate/remediate as applicable |
| S1 | Crash/ANR in a critical journey, duplicate Create/Start/End, wrong ride/route authority, unusable navigation or account deletion, policy blocker | Release blocker; fix and rerun affected plus regression gates |
| S2 | Recoverable functional failure without unsafe state or data loss; significant accessibility/performance regression | Fix before release or record explicit owner and approved risk decision |
| S3 | Cosmetic or low-impact issue with a clear workaround | May defer with task, evidence, and product approval |

Flaky tests are failures. Quarantine requires a linked defect, owner, expiry date, and an independent deterministic gate for the affected behavior.

## Release-candidate sign-off

A candidate is eligible for sign-off only when:

- automated gates are green on the exact candidate commit;
- every applicable critical-journey row has current evidence;
- zero S0/S1 defects remain, and every S2 has an approved disposition;
- backend, app, package, certificate, version, and environment identifiers match the evidence index;
- security/privacy and Play declarations match observed behavior;
- DHU and Play-installed real-vehicle claims have their required provenance;
- known limitations and rollback/hold conditions are documented.

Required sign-off entries: engineering, QE executor, backend/release operator, security/privacy, product/policy, and final release approver. One person may fill multiple roles, but each decision and timestamp remains explicit.
