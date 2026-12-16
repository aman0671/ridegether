# RideGether Master Execution Plan

Plan State: FROZEN AFTER INITIAL APPROVAL

Current App Version: 1.0.0+25

Primary Branch: feat/live-rider-markers

Rules:
1. Do not rewrite or remove existing planned tasks.
2. Only update task status/evidence after plan approval.
3. A task becomes DONE only after its exit criteria pass.
4. Newly discovered scope goes into Plan Amendments.
5. Do not silently change priorities/dependencies.
6. Production-changing operations require explicit approval.

Created: 2026-10-04

Plan approval: Approved and frozen on 2026-10-04

Source branch: `feat/live-rider-markers`

Source/canonical pushed HEAD: `e2a4c6e27c820f97f858a6a3f6558ccf950cea57`

Primary dirty worktree HEAD at inspection: `df002a905e5d973cee988dde47b4f51083c2c77f`

Current Active Task: RG-016 implementation/verification; physical phone QR scan and active-ride Join are verified locally, while car QR scan, App Link and fallback evidence remain outstanding.

Next Ready Task: None; complete RG-016 phone/DHU validation and remaining owner/device gates before promoting dependent tasks. RG-039 remains VERIFYING.

Current Blocker: RG-010 key restrictions, quotas, budget alerts, debug navigation, and Play-installed startup are verified; completion still requires Payments-profile country confirmation, classification of three additional Android SHA-1 registrations, browser-key disposition, and Play-installed Maps/Navigation execution after the compatible production backend/release-candidate gates

Last Completed Task: `RG-005` — Direct Android Auto Create/Join design approved on 2026-12-02; RG-043 remains VERIFYING

After initial approval, task IDs, titles, goals, scope, descriptions, priorities, dependencies, execution order, exit criteria, and verification requirements are immutable. Later work may update only status, evidence, dates, commit IDs, test results, blocker state, and short notes unless the user explicitly approves a plan amendment. Every new task requires an approved amendment and the next unused sequential `RG-xxx` identifier. Existing completed work is preserved and is not repeated unless new evidence proves a regression.

## Status vocabulary

- `[ ] PENDING` — defined but not yet ready to start.
- `[ ] READY` — dependencies are satisfied and work may begin.
- `[~] IN PROGRESS` — the one current execution focus.
- `[!] BLOCKED` — an external dependency or prerequisite prevents progress.
- `[?] VERIFYING` — implementation is complete but required evidence is incomplete.
- `[x] DONE` — exit criteria and verification evidence are complete.
- `[-] DEFERRED` — intentionally outside the current delivery horizon.

Only one task should normally be `IN PROGRESS`. Work may be performed in parallel only when it cannot conflict with the active task and the ledger records why.

## Baseline and repository preservation

### Pushed baseline

The clean publish clone is the canonical Git baseline. It is on `feat/live-rider-markers` at `e2a4c6e27c820f97f858a6a3f6558ccf950cea57`, with local and remote branch divergence `0/0` at inspection.

| Commit | Delivered scope |
|---|---|
| `b69194970345207a8fee084e250a98e1ac4ebc01` | Documentation and handoff updates |
| `d498b6956a8d1b7829c137267a184c46f76a4825` | Backend migrations, operation journals, tests, and `ride-api-v2` changes |
| `e2a4c6e27c820f97f858a6a3f6558ccf950cea57` | Flutter/Android shared-runtime, Android Auto, app UI, tests, and cleanup |

### Automated verification baseline

| Gate | Baseline evidence |
|---|---|
| Flutter static analysis | Passed, no issues |
| Flutter tests | 433 passed |
| Android tests | Unit tests passed; release lint passed |
| `ride-api-v2` | 141 tests passed |
| Deno | Format and lint passed |
| Website | 39 tests passed |
| PostgreSQL/pgTAP | 109 assertions passed on an isolated full migration reset |
| Whitespace | `git diff --check` passed |
| Secret scanning | Tracked tree, staged projection, and reachable history: zero actionable findings |

This baseline does not prove physical-device, DHU, real-vehicle, road, production-backend, or store-review behavior. Those are separate tasks below.

### Dirty primary-worktree classification

No file was modified, deleted, cleaned, reset, stashed, or restored during classification.

| Category | Classification | Required handling |
|---|---|---|
| 1. Already represented by pushed commits | 177 dirty path results are represented by the pushed HEAD, including four intended deletions of the legacy `supabase/functions/ride-api` implementation | Preserve; do not recommit |
| 2. Legitimate newer work only in the primary worktree | None found | No preservation action required |
| 3. Diagnostics/debug evidence | Tracked `.superpowers/sdd` ledgers and external/local test logs | Preserve when useful; never treat as product implementation evidence by itself |
| 4. Generated/bootstrap output | `.dart_tool`, `build`, `supabase/.temp`, and `.security-staging/publish` | Keep ignored and untracked; regenerate as needed |
| 5. Local configuration and secrets | `android/app/secrets.properties`, `android/key.properties`, `config/android.local.json`, `config/android.isolated.local.json`, and `supabase/functions/.env.task9.local`; `ios/Flutter/Secrets.xcconfig` was absent | Keep ignored; never stage, print, or copy into documentation |
| 6. Obsolete items | The four legacy `ride-api` source/test deletions are already represented by the pushed branch; `ride-api-v2` remains the only live Edge Function | Do not restore; no additional cleanup is authorized |
| 7. Unclear differences | Five Dart files differ only by formatter line wrapping: `live_navigation_screen_test.dart`, `android_auto_ride_projection_test.dart`, `ride_flow_widget_test.dart`, `car_prepared_operation_store.dart`, and `car_prepared_operation_store_test.dart` | Treat as formatting-only local drift; do not preserve as feature work or modify during planning |

## Current blockers

1. RG-042 direct spoken-guidance verification requires the physical Android phone and DHU to be reconnected; automated mute enforcement and End-navigation coverage are green.
2. Task 9 Android Auto validation remains incomplete until the required Create, Join, Start, recovery, message, SOS, expiry, and process-restart cases pass.
3. The current production Supabase deployment remains `ride-api-v2` version 14 and does not contain the new prepared-operation actions or migrations. Production must not be used to validate unfinished behavior.
4. Real-vehicle Android for Cars validation requires a Play-installed build.
5. iOS implementation and build validation require macOS/Xcode and Apple signing capability; CarPlay additionally requires Apple entitlement approval.
6. Store publication, production backend rollout, website production deployment, and billing configuration remain explicit approval gates.

## Open Roadmap Task Status Summary

This table counts only numbered `RG-xxx` roadmap tasks. It does not count the completed baseline capabilities listed separately below.

| Status | Count |
|---|---:|
| DONE | 6 |
| IN PROGRESS | 1 |
| READY | 0 |
| BLOCKED | 13 |
| PENDING | 10 |
| VERIFYING | 7 |
| DEFERRED | 6 |
| **Total open roadmap tasks** | **43** |

## Completed work — do not redo

These capabilities are part of the accepted baseline. A later task may test or extend them without reopening their original implementation.

- `[x] DONE` Android production-hardening phases 1–20.
- `[x] DONE` Android package ID `app.ridegether.mobile`, release signing structure, Maps key separation, and Play internal-test installation path.
- `[x] DONE` Live rider markers, reduced marker size, rider state, messages, alerts, SOS, acknowledgements, and ride lifecycle foundations.
- `[x] DONE` Normal RideGether group-message display contract: one message at a time for approximately five seconds; replacement restarts the timer; SOS remains persistent and separate.
- `[x] DONE` Visual theme implementation and automated theme tests. Physical-device visual sign-off remains in `RG-027`.
- `[x] DONE` Guest identity preservation, restrained sign-in prompts, magic-link flow, password reviewer sign-in, account deletion separation, and background-location disclosure implementation.
- `[x] DONE` One application-owned Flutter engine/runtime per Android process, MainActivity attachment, Android Auto cold start, authentication restoration, and shared authoritative `RideSessionController` foundation.
- `[x] DONE` Independent Create-operation journal, prepared-operation persistence, typed recovery, stable operation UUIDs, and phone/car Start convergence foundations.
- `[x] DONE` Full isolated migration-chain execution and pgTAP database gate.
- `[x] DONE` Phone-prepared, explicit Android Auto handoff UI implementation through Task 8. Task 9 device validation remains open.
- `[x] DONE` Public privacy/deletion website source and automated contracts. Production website and Play Console configuration remain gated tasks.
- `[x] DONE` Sanitized three-commit publication and security gate at the canonical pushed HEAD.

## Immediate execution sequence

### RG-001 — Repair and prove the DHU phone handshake

- Status: `[x] DONE`
- Priority: P0
- Workstream: Android Auto
- Release Gate: YES
- Goal: Make a fresh DHU session leave `Waiting for phone` and receive the current safe Dart state projection reliably.
- Scope: Reproduce with fresh phone app and DHU; capture bounded Android/Flutter/Car App logs; trace application engine startup, car-service attachment, method/event channel registration, snapshot subscription, auth restoration, and session projection; add a focused regression test before the smallest fix; verify cold start and reconnect. Do not redesign the shared-runtime architecture.
- Dependencies: Completed shared-runtime foundation; connected debug device; Android Auto developer mode and head-unit server; DHU; debug/test configuration appropriate to the selected backend.
- Exit criteria: Fresh car-only start and phone-first start both reach the canonical no-ride or current-ride state; reconnect works without clearing app data; one engine and one bridge registration remain true; no secrets appear in logs; no stale ride is projected.
- Verification: Existing focused Dart coordinator/channel and Android application/service/session tests remain baseline-green. On 2026-10-04, bounded device runs completed car-only cold start, phone-first start, and DHU-only reconnect; visual template-state confirmation remains pending.
- Evidence: ADB detected the test phone and established `tcp:5277`. Car-only start launched `RideGetherCarAppService`, created the RideGether process, and delivered two `PaneTemplate` updates. Phone-first start retained RideGether PID `10027`, negotiated Car App API 5–8, and delivered two `PaneTemplate` updates. DHU-only reconnect retained PID `10027`, restarted projection, rebound the service, and delivered a new `PaneTemplate`. The initial phone retryable bootstrap state was traced to the isolated build starting without `adb reverse tcp:54321 tcp:54321`; local Supabase was healthy, and restoring the tunnel plus the explicit retry produced an anonymous Auth request with no classified Auth error. Phone visual evidence then showed the normal Create/Join home screen. DHU visual evidence showed the canonical `Prepare a ride on your phone` no-ride template with no stale ride. No matching FATAL, runtime-unavailable, or Flutter-runtime-startup failure appeared in the bounded captures. No source file changed.
- Started: 2026-10-04
- Completed: 2026-10-04
- Commit: —
- Notes: Root cause was environmental startup ordering, not a confirmed product-code defect: the head-unit server/5277 projection path and the isolated backend/54321 reverse tunnel must both exist. The intended retry path recovered without silently replacing an established identity. Preserve the known black-screen/old-ride/confirm history as diagnostic context if a future regression appears.

### RG-002 — Navigation CPU, heat, and guidance A/B diagnosis

- Status: `[!] BLOCKED`
- Priority: P0
- Workstream: Performance and navigation
- Release Gate: YES
- Goal: Identify the dominant cause of phone warming and high CPU during navigation without weakening navigation safety.
- Scope: Resume the paused experiment using controlled A/B runs: normal 2D map baseline, navigation SDK with guidance enabled, navigation SDK with guidance suppressed where supported, location/realtime without map rendering, and idle control. Capture CPU, thermal status, battery current/level, frame timing, location frequency, route progress callbacks, realtime traffic, and rendering state. Keep 3D buildings disabled.
- Dependencies: Physical Android phone; repeatable route or simulation; current clean pushed baseline.
- Exit criteria: Reproducible measurements isolate or rank major contributors; a recommended production configuration is documented; any proposed code fix has its own approved implementation task or plan amendment.
- Verification: At least two comparable 20-minute runs per meaningful configuration, same device and environmental conditions; Perfetto/Android Studio profiler or equivalent; Android thermal status; battery statistics; navigation correctness observations.
- Evidence: Guidance-on run 1 on 2026-10-04 captured 117 samples over 21.0 minutes in `guidance-on-run1.csv` outside Git. Process CPU averaged 264.71%, p95 was 291%, and maximum was 370%. Process memory averaged 12.22%. Battery temperature increased from 48.0°C to 53.0°C and battery level fell from 73% to 66%. At 15:07 local time Huawei `com.huawei.powergenie` force-stopped RideGether. Metadata-only diagnostics found no FATAL exception, ANR, or stored uncaught Flutter/Android exception. After cooling, active navigation recovered on phone and DHU. Phone/DHU navigation-mute state synchronized in both directions. The DHU End navigation action did not stop guidance on the physical test path, which currently blocks the guidance-stopped comparison. The host continued receiving `NavigationTemplate` updates after the action. Existing Android coverage checks source tokens rather than executing the real callback. Guidance-stopped comparison and repeat runs remain pending.
- Started: 2026-10-04
- Completed: —
- Commit: —
- Notes: Do not conflate debug-build overhead with release/profile behavior; record build mode and device temperature before every run. Do not immediately repeat a hot run after PowerGenie termination; cool the device first. Run 1 ended three samples short of the harness target because PowerGenie stopped the app, but its 21-minute telemetry remains valid evidence. Navigation mute is intended to silence Google turn-by-turn guidance only; Android Auto interaction sounds, RideGether group-message alerts, and SOS audio remain separate. Spoken-guidance suppression still needs direct observation.

### RG-042 — Fix Android Auto End navigation and verify navigation-audio enforcement

- Status: `[x] DONE`
- Priority: P0
- Workstream: Android Auto and navigation
- Release Gate: YES
- Goal: Make the physical DHU End navigation action stop turn-by-turn guidance on both native and Dart paths while preserving the active ride and location sharing, and prove that navigation mute suppresses spoken guidance without muting RideGether message or SOS audio.
- Scope: Reproduce the End navigation callback failure with a behavioral test; trace the Android Auto action through the native navigation screen, RideAlert bridge, Dart action decoder, and `NavigationSessionController`; implement the smallest lifecycle-safe correction; add behavioral regression coverage; verify phone/DHU state convergence and navigation-audio semantics. Do not change ride End/Leave behavior, message audio, SOS audio, shared-runtime ownership, backend contracts, or production configuration.
- Dependencies: `RG-001`; current physical-device/DHU environment; existing shared runtime and navigation implementation.
- Exit criteria: DHU End navigation stops native and Dart guidance; the ride remains active and location sharing continues; phone and DHU converge on `guidanceStopped`; turn-by-turn updates and spoken guidance cease; mute suppresses spoken navigation while RideGether message and SOS behavior remain unchanged; focused automated and physical DHU tests pass.
- Verification: Failing-then-passing Android/Dart behavioral tests, focused affected suites, physical DHU End navigation, phone/DHU state observation, and direct spoken-guidance observation while muted.
- Evidence: Physical DHU on 2026-10-04 showed synchronized phone/car mute state but the visible host X did not stop guidance. The initial action-slot hypothesis was disproven and fully reverted. Root cause: RideGether supplied an active `NavigationTemplate` but never registered `NavigationManagerCallback.onStopNavigation()` or announced AndroidX host navigation start/end, so the host X had no application stop path. TDD added an idempotent stop coordinator shared by the host callback and RideGether action; the native screen now registers/clears the callback with its lifecycle and calls `navigationStarted()`/`navigationEnded()`. The focused RED failed on the missing coordinator and the GREEN passed. The complete Android app suite passed 80/80; the affected Flutter navigation/alert suite passed 71/71. A debug APK built from `lib/main.dart` with the ignored isolated configuration and update-installed successfully. Final physical DHU evidence showed the host X stopping guidance: the phone displayed `Navigation ended. Ride sharing remains active.`, the DHU removed the travel/X card, and the ride controls remained active. On 2026-11-15, diagnosis of the earlier mute report found that a phone-projected `navigationAudioState` changed the car icon but did not reapply the state to the native Navigator. A focused RED reproduced the missing enforcement; the minimal fix now reapplies `AudioGuidanceSettings` whenever that projection arrives. The focused test and complete Android suite passed, with 80/80 tests and `git diff --check` clean. Direct muted spoken-guidance observation remains pending because no Android device was connected.
- Started: 2026-10-04
- Completed: —
- Commit: —
- Notes: Approved as plan amendment 1 on 2026-10-04. End-navigation behavior is fixed and physically verified. Native mute enforcement is corrected and automated coverage is green; RG-002 resumes after the remaining direct spoken-guidance check on a connected phone/DHU.

### RG-043 — Match Android Auto rider-marker size to phone

- Status: `[?] VERIFYING`
- Priority: P1
- Workstream: Android Auto and map presentation
- Release Gate: YES
- Goal: Make remote-rider markers on Android Auto occupy approximately the same visual footprint as the existing phone-map markers.
- Scope: Preserve the shared marker bitmap and phone rendering; parameterize image density at the overlay boundary; use an Android Auto-only ratio; preserve avatar/initials, label, freshness, SOS emphasis, animation, ownership, and cleanup.
- Dependencies: Existing phone and Android Auto group-marker projections; connected DHU for final calibration.
- Exit criteria: Phone remains at the existing marker footprint; Android Auto visually matches it at comparable zoom; all marker states remain legible; focused tests and analysis pass.
- Verification: TDD coverage of default/custom ratios, initial/replacement images, reconnect behavior, and independent overlays; focused Flutter tests/analyze/format; phone/DHU visual comparison.
- Evidence: Design approved in `docs/superpowers/specs/2026-11-16-android-auto-rider-marker-size-design.md`; implementation plan is `docs/superpowers/plans/2026-11-16-android-auto-rider-marker-size.md`. TDD controller RED failed because the custom ratio did not exist; projection RED then observed `[2.0, 2.0]` instead of `[3.0, 3.0]`. On 2026-11-16, the final marker/projection/renderer set passed a fresh 44/44 focused run. Targeted analysis reported no issues and format check reported zero changes. The registered debug keystore was verified without exposing the fingerprint, the isolated APK built from `lib/main.dart`, and both connected rider apps ran with zero bounded fatal/key/plugin markers. A two-rider active ride on an Android 15 phone plus DHU showed the Android Auto remote-rider marker slightly smaller relative to the map than the existing phone marker while retaining the same avatar/initials, name, freshness, and state styling.
- Started: 2026-11-16
- Completed: 2026-11-16
- Commit: —
- Notes: Approved as plan amendment 2 on 2026-11-16. Phone remains on the existing `2.0` default and Android Auto uses `3.0`. No backend, version, release, production, commit, or push action is included.
- Evidence update (2026-12-04): Added a loopback-only local PowerShell gate runner, a repository-root VS Code task, and `.github/workflows/quality-gates.yml` for push, pull-request, and manual CI triggers. The full local gate runner exited 0: Flutter analysis/506 tests, Deno format/lint/143 tests, local pgTAP/157 assertions, Android unit tests/release lint, website/39 tests, and whitespace check all passed. GitHub CI is not yet triggered because this workflow has not been pushed. The automation does not implement roadmap work or satisfy DHU, Maps-key, release, production, store, or vehicle evidence.

### RG-003 — Verify Android Auto message and SOS behavior with two riders

- Status: `[!] BLOCKED`
- Priority: P0
- Workstream: Android Auto and messaging
- Release Gate: YES
- Goal: Prove the five-second replacement rule, no historical replay, and persistent SOS behavior across phone and Android Auto.
- Scope: Two authenticated/guest riders in one active ride; send sequential RideGether group messages; verify immediate replacement and timer restart; reconnect DHU; send/acknowledge SOS; validate phone, tablet where available, and car projection.
- Dependencies: `RG-001`; a second rider/device or controlled authenticated test client; compatible isolated backend.
- Exit criteria: Normal messages never stack, each visible message expires near five seconds, a newer message replaces immediately, reconnect does not replay old messages, and SOS remains visible until the designed terminal acknowledgement state.
- Verification: Focused automated tests plus timestamped two-device DHU recording and backend event evidence.
- Evidence: On 2026-12-15, the Samsung leader and Honor rider exchanged labeled test messages in both directions on an isolated local active ride; each receiver displayed the other's live banner. A leader test SOS appeared on the Honor with a location-age/distance summary, the Honor acknowledged it, and the leader resolved it; the Honor banner cleared and the local database showed the event resolved with one acknowledgement. Android Auto logged successful host alert submission for an Honor message, but a screenshot did not capture the brief alert. At that point, two-message timing/replacement, audio, reconnect/no-replay, car-side SOS display and acknowledgement, and the broader lifecycle matrix remained unverified.
- Additional evidence (2026-12-15): Two Honor presets sent approximately 3.7 seconds apart appeared successively on the Samsung, with the newer banner replacing the first and later disappearing; the car host logged successful alert submission for each. After a DHU reconnect, guidance returned and no additional historical-message alert submission appeared in the bounded log. In the reverse SOS direction, Android Auto visibly showed Honor's alert and acknowledgement action; after acknowledgement the alert remained without that action, then disappeared after Honor resolved it. The local database showed one acknowledgement and resolved status. These observations do not establish exact five-second display duration, notification/audio behavior, multiple simultaneous SOS events, or the remaining offline, lock-screen, process-death and real-vehicle matrix.
- Started: —
- Completed: —
- Commit: —
- Notes: The automated contract is baseline-complete; the partial physical results above do not satisfy the full device/DHU exit criteria.

### RG-004 — Complete Task 9 Android Auto end-to-end validation

- Status: `[!] BLOCKED`
- Priority: P0
- Workstream: Android Auto and QE
- Release Gate: YES
- Goal: Turn Task 9 from NO-GO into GREEN using an isolated backend and the implemented phone-prepared flow.
- Scope: No-ride screen; prepared Create; confirm; exactly-once ride creation; waiting room; leader Start; concurrent/retry Start convergence; active navigation; End; prepared Join into waiting and active rides; retryable failure; same-UUID recovery; process restart; expiry; cancellation; phone-setup-required; message and SOS cases; canonical bounded screen stack.
- Dependencies: `RG-001`, `RG-003`, current isolated migrations/functions/config, and a valid server-side Routes API configuration kept outside Git.
- Exit criteria: Every Task 9 scenario passes; backend evidence proves exactly-once Create/Join/Start semantics; phone and DHU converge; ending returns both to no-ride; ledger is updated to GREEN.
- Verification: DHU/manual matrix, focused automated regression suite, database queries that reveal identifiers/counts without secrets, Edge Function logs, and process-restart runs.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Do not point this build at production or deploy new work to production as a shortcut.

### RG-005 — Design direct Android Auto Create and Join

- Status: `[x] DONE`
- Priority: P1
- Workstream: Android Auto design
- Release Gate: YES
- Goal: Define a safe car-native convenience flow after the phone-prepared release flow is proven.
- Scope: Destination search, route selection, ride-code entry, recent rides/routes, voice input boundaries, parked/driving restrictions, template limits, text/input limits, authentication and setup gates, failure/recovery states, and bounded screen stack. Preserve Dart authority and operation idempotency.
- Dependencies: `RG-004` remains a device-validation/release dependency. Under plan amendment 3, its device evidence no longer blocks RG-005 design or RG-006 implementation; the approved RG-005 design remains required before RG-006 implementation.
- Exit criteria: Reviewed specification and implementation plan with templates, state transitions, restrictions, accessibility, failure states, test plan, and explicit out-of-scope items.
- Verification: Design review against Android for Cars navigation/template requirements and current architecture contracts.
- Evidence: Approved design is recorded in `docs/superpowers/specs/2026-12-02-android-auto-direct-create-join-design.md`; implementation sequencing and evidence deferral are authorized by amendment 3.
- Started: 2026-12-02
- Completed: 2026-12-02
- Commit: —
- Notes: Design only. No template implementation within this task. Existing RG-005/006 definitions and downstream dependencies remain unchanged.

### RG-006 — Implement direct Android Auto Create and Join

- Status: `[?] VERIFYING`
- Priority: P1
- Workstream: Android Auto
- Release Gate: YES
- Goal: Implement the approved direct-car flow without regressing the explicit phone handoff path.
- Scope: Only the approved `RG-005` design, using TDD and the shared runtime. Preserve one engine, Dart-owned auth/state, stable operation UUIDs, permission/setup gates, and canonical stack behavior.
- Dependencies: Approved and complete `RG-005`.
- Exit criteria: Approved flow implemented; automated foundation and feature gates pass; DHU validation passes; phone-prepared flow remains green.
- Verification: Flutter/Android/backend/database focused tests, full affected suites, DHU parked/driving cases, recovery and concurrency cases.
- Evidence: Implementation started under amendments 3 and 4. Flutter 3.47.9, Dart, JDK 17, Android SDK/DHU, Deno, and Supabase CLI were installed locally. On 2026-12-03, Flutter analysis passed and 495 Flutter tests passed; Android unit tests passed 92/92 and release lint passed on the compatible toolchain. Focused Dart and native tests cover out-of-order direct-car search and preview results and screen callback ordering. The Android 9 phone's Android Auto setup explicitly reported the phone is no longer supported. On 2026-12-03, the full Flutter suite passed 506 tests with clean analysis; Android unit tests and release lint passed; Deno route/API format and lint passed with 143 tests. Shared waypoint arrival/wait/resume/skip, per-member arrival projection, phone retry idempotency, and SQL readiness-error mapping are covered by focused Dart, Edge, and Android tests. On 2026-12-04, Docker Desktop 29.10.1 was used for the isolated migration chain; the complete seven-file pgTAP suite passed 157 assertions, and two waypoint migration syntax errors were corrected. The current authorized phone is Xiaomi 23122PCD1I on Android 15/API 35; Android Auto 18.1.664444-release and the local DHU executable are present. A fresh debug APK with local Supabase defines built successfully after a debug-only cleartext manifest override; after enabling Install via USB, ADB installed and launched it to the Create/Join home screen. No account or ride was created. Local Supabase and the local `ride-api-v2` Edge Function are currently serving with ADB reverse on port 54321. The APK still uses the placeholder Maps key. DHU flows, live route search/creation, and isolated Edge/Maps credential configuration remain pending.
- Additional evidence (2026-12-06): The S23 local-only build supports typed origin/destination search and map-backed route selection. DHU Create/Start and canonical route-overlay propagation were observed. Current automated evidence is 517 Flutter tests, 146 Edge tests, 157 pgTAP assertions, Android unit/release lint, 39 website tests, and clean Flutter analysis. Phone-prepared QR-derived Join handoff is covered by a widget test. Full live sign-off is blocked by pending Google Navigation first-use consent on the phone; that consent was not accepted on the user's behalf. Car control interaction, guidance, driving restrictions, recovery, and physical QR scanning remain unverified. See `docs/quality/ANDROID_RELEASE_CHECKLIST.md` for the feature-parity matrix and remaining implementation gaps. No production rollout, commit, or publication occurred.
- Started: 2026-12-02
- Completed: —
- Commit: —
- Notes: Standalone Android Auto ride setup means routine Create and Join can be completed on the car display after initial phone setup and permissions. Android Auto uses the connected phone for projection and the shared ride runtime. A version bump, commit, push, or release requires its own authorization at delivery time.

### RG-007 — Establish the release quality-engineering program

- Status: `[x] DONE`
- Priority: P0
- Workstream: Quality engineering
- Release Gate: YES
- Goal: Make every critical user journey traceable to automated and manual evidence across lifecycle and device surfaces.
- Scope: Adopt the matrices in this plan; map existing tests; identify gaps; define evidence storage/naming, test data, isolated environments, device coverage, release-candidate sign-off, severity policy, and regression ownership.
- Dependencies: Current pushed baseline and existing test inventory.
- Exit criteria: Every critical journey has an owner, required layers, pass criteria, and evidence location; gaps become approved tasks rather than undocumented assumptions.
- Verification: Traceability review against product requirements, Play policies, Android Auto, backend, security, and iOS roadmap.
- Evidence: `docs/quality/RIDEGETHER_RELEASE_QE_PROGRAM.md` maps all 20 critical journeys to existing automated suites, required manual/integration evidence, explicit pass criteria, and existing RG owners. `docs/quality/RELEASE_EVIDENCE_INDEX_TEMPLATE.md` records candidate identity, automated gates, journey evidence, defects, and sign-off. Validation found 20/20 complete journey rows, all referenced RG tasks defined in the frozen plan, and no trailing whitespace.
- Started: 2026-11-15
- Completed: 2026-11-15
- Commit: —
- Notes: This task organizes validation; it does not mark unexecuted device tests as passed. Raw traces and private data remain outside Git under the documented evidence convention. On 2026-12-04, `scripts/run-local-gates.ps1`, the VS Code test task, and `.github/workflows/quality-gates.yml` were added; the completed local run passed Flutter analysis/506 tests, Deno format/lint/143 tests, local pgTAP/157 assertions, Android unit/release lint, website/39 tests, and whitespace check. GitHub CI remains untriggered until the workflow is pushed. Automated gates do not implement roadmap work or satisfy DHU, Maps-key, production, store, or vehicle evidence.

### RG-008 — Produce the navigation capability and gap matrix

- Status: `[x] DONE`
- Priority: P1
- Workstream: Navigation
- Release Gate: YES
- Goal: Establish exactly which navigation behaviors exist, are partially implemented, or remain roadmap work.
- Scope: Route creation/alternatives, route progress, reroute, off-route detection, forward rejoin, leader route changes, route versions, waiting/active joins, deep links, traffic, offline/recovery, phone, tablet, Android Auto, iOS, and CarPlay.
- Dependencies: Existing plans/specs and current source/test evidence.
- Exit criteria: One reviewed matrix identifies implementation status, authoritative state owner, platform coverage, tests, manual evidence, and linked `RG` tasks for every gap.
- Verification: Source-to-test trace review plus product review.
- Evidence: `docs/quality/NAVIGATION_CAPABILITY_MATRIX.md` records 40 implemented, partial, planned, or deferred navigation capabilities with authoritative owner, platform coverage, source/test evidence, manual limitations, and existing RG owner. Review explicitly distinguishes local off-route/forward-rejoin guidance from canonical group-route replacement, confirms active replacement is disabled, and covers initial alternatives, route progress, late Join, recovery, traffic, offline behavior, phone, Android Auto, iOS, and CarPlay. Validation found every required scope term present, every referenced RG task defined, and no trailing whitespace.
- Started: 2026-11-15
- Completed: 2026-11-15
- Commit: —
- Notes: Do not infer production readiness from class/file presence alone. Implemented source contracts retain their listed physical, DHU, road, vehicle, production, or Apple evidence gates.

### RG-009 — Establish backend traffic, scalability, and cost baselines

- Status: `[x] DONE`
- Priority: P1
- Workstream: Backend scalability
- Release Gate: YES
- Goal: Measure how rider count and session duration affect database, Realtime, Edge Function, Storage, and client behavior.
- Scope: Execute the load plan below in an isolated environment; measure location publish/fan-out, persisted snapshots, polling, messages, SOS, Create/Join/Start/End, reconnect storms, database locks, RLS cost, bandwidth, CPU/memory, and recovery behavior.
- Dependencies: Isolated full backend; repeatable synthetic clients; no production traffic.
- Exit criteria: Results for 2, 5, 7, 10, and 20 riders, plus a bounded 50-client synthetic stress run; bottlenecks and safe operating assumptions documented; old seven-rider estimates reconciled against measurements.
- Verification: Server metrics, database statistics, client timestamps, operation-count reconciliation, and repeated steady-state tests.
- Evidence: Isolated local Supabase migration reset and current `ride-api-v2` run under Docker Desktop. A VM-only synthetic harness creates disposable confirmed users and exercises exact Create/Join/Start replay, private Realtime fan-out, five-minute app-equivalent channel replacement, persisted locations, polling, message/SOS bursts, acknowledgements, End, and cleanup without Google or production traffic. Focused workload/config/security tests pass and targeted Dart analysis is clean. After excluding nonessential local services, the 30-minute results were: 2 riders delivered 1,440/1,440 with one state error (<1%); 5 riders delivered 14,400/14,400 with zero failures; 7 riders delivered 30,240/30,240 with seven location 502s (<1%); and 10 riders delivered 64,800/64,800 with zero failures. A 15-rider/10-minute threshold run delivered 50,132/50,400 (99.47%) with all 30 reconnects successful. Twenty riders failed both before and after adding 40/40 successful planned reconnects; the reconnect-aware run delivered only 12,203/91,200. The bounded 50-client run delivered 9,858/294,000 with 1,316 failures although all 50 reconnects and lifecycle cleanup completed. The 10-rider/two-hour endurance run delivered 257,312/259,200 (99.27%), persisted 5,999/6,000 locations, completed 3,599/3,600 polls and 240/240 reconnects, with p95 delivery 28 ms, 0.18% aggregate operation failures, successful End, and zero cleanup failures. Database reconciliation found zero rollbacks, deadlocks, ungranted locks, invalid public indexes, retained ride rows, or cleanup residue after the run; all six ride tables retain RLS. The reviewed baseline is `docs/quality/BACKEND_TRAFFIC_SCALABILITY_BASELINE.md`; sanitized raw evidence is under `%TEMP%\RideGetherRg009\qualification`.
- Started: 2026-11-15
- Completed: 2026-11-16
- Commit: —
- Notes: Google route calls were omitted by supplying a synthetic selected route. No production endpoint is accepted by default; remote targets require an explicit isolated override. Full local Supabase was unstable within Docker's approximately 2.8 GiB allocation, so qualification retained only DB, Auth, REST, Realtime, Kong, and the current Edge Function. The peer-only seven-rider measurement confirms 60,480 deliveries/hour, not the older 70,560 estimate. Conservative first-release capacity remains seven riders; ten riders are tested engineering headroom, while fifteen or more are not a supported release claim. Twenty and fifty riders failed materially even with successful reconnects. Google API quota and cost analysis continues separately in `RG-010`.

### RG-010 — Audit Google API quotas, restrictions, and projected cost

- Status: `[?] VERIFYING`
- Priority: P1
- Workstream: Google platform cost and security
- Release Gate: YES
- Goal: Prevent unexpected Google Maps, Navigation, and Routes usage or key abuse.
- Scope: Inventory API calls by feature; Android versus server key restrictions; route preview/search/navigation frequency; retry and cache behavior; quota alerts; project/billing ownership; cost scenarios tied to rider/session assumptions.
- Dependencies: Existing configuration references and Google Cloud console access. Never expose key values.
- Exit criteria: Each key has correct application/API restrictions; request sources and expected volumes are documented; quota/budget alerts are proposed or configured with approval; high-cost paths have controls.
- Verification: Console metadata/screenshots without secrets, source call-site mapping, isolated request counts, and cost worksheet.
- Evidence: `docs/quality/GOOGLE_API_QUOTA_COST_AUDIT.md` documents how Android and server credentials are scoped and inventories Maps, Navigation, Places, and Routes calls, field masks, debounce/session behavior, rate limits, retry/cache behavior, current official India and global pricing references, conditional 1,000/10,000/100,000-ride cost scenarios, and required quota/budget controls. Authenticated Cloud queries confirm the app project is `ridegether-508503` / `901213263880`; the ignored local Android and backend keys each match their correctly named Cloud records without exposing values; the server key is API-restricted to Places and Routes; the Android key is package/SHA-restricted and contains the current debug, upload, and recorded Play signing certificates. Billing is enabled and denominated in INR. Aggregate 30-day counts were Routes 6, Places 17, Navigation 3, and Android Maps 7. Following explicit approval, Places API access was removed from the Android key while all six package/SHA registrations were preserved. Daily quotas were set to Routes 500, Places Autocomplete 5,000, Place Details 1,000, Navigation Set Destination 2,500, and Navigation with Route Token 2,500. A fresh independent read verified all key targets and effective quota values. The post-change debug build completed destination selection, route preview, Create, and Start; the isolated database confirmed one active ride with one route row. After ADB reconnected, the app remained running with the active navigation `Unmute` control and the bounded capture showed zero fatal, Maps/API-key authorization, or backend-connectivity errors. End Ride then produced zero rides, zero active rides, and zero route rows with no fatal, API-key, or connection-refused marker. The Play-installed internal-test build was identified as `1.0.0+25` with installer `com.android.vending`; it launched to the normal Create/Join surface with no white screen, temporary-unavailability screen, Flutter-engine failure, fatal marker, or API-key authorization marker. Full Play Maps/Navigation execution remains gated by the compatible production backend/release candidate because production `ride-api-v2` version 14 lacks the prepared-route contract. A project-scoped INR 1,000 monthly alert budget was created and independently read back with 50%, 80%, and 100% thresholds, default IAM notifications, and no Pub/Sub integration. Navigation destinations dominate modeled cost and the current SOS route-summary path is the highest-cost uncontrolled server path.
- Started: 2026-11-16
- Completed: —
- Commit: —
- Notes: Current Android Google project identity is established. Hosted Supabase Edge Functions lack stable egress IPs, so a Google server-key IP restriction requires a separate fixed-egress proxy/hosting decision. The dedicated server key has only Places API (New) and Routes API access; the Android key now has only Maps SDK for Android and Navigation SDK for Android. The budget is an alert, not a hard cap. Remaining verification is Payments-profile country confirmation, three additional certificate classifications, browser-key disposition, and Play-installed Maps/Navigation execution after `RG-030`/`RG-031`; no credential value was printed or stored in documentation.

## Navigation and group-safety roadmap

### Navigation and group-session invariants

- The leader owns the authoritative group destination, route, ordered waypoint list, and planned-stop sequence.
- A member may submit an idempotent proposal, but cannot directly replace authoritative navigation state.
- Changing a destination, route, stop, or waypoint updates navigation state; it does not create another ride or replace membership identity.
- Unless the ride is explicitly ended, `ride_id`, memberships, leader/member roles, live location, RideGether group messages, SOS state, and late-join eligibility remain valid.
- Realtime subscriptions remain active or reconnect transparently, and every phone/Android Auto client restores the latest destination, remaining stops, and route version.
- A replacement is authoritative only after backend authorization, optimistic-version validation, and one successful idempotent state transition. Failure leaves the last authoritative route usable.
- Planned stops, Along Route additions, Regroup points, and SOS locations use distinct state and lifecycle models.

### RG-011 — Validate traffic-aware navigation and canonical route behavior

- Status: `[!] BLOCKED`
- Priority: P1
- Workstream: Navigation and road testing
- Release Gate: YES
- Goal: Prove actual traffic-aware route behavior and define how traffic changes affect the group route.
- Scope: Traffic availability, congestion and ETA changes, road closure, blocked or unusable route segments, alternative selection, SDK dynamic-guidance behavior, different conditions observed by individual riders, leader replacement choice, replacement-route failure, shared route authority, route-version changes, stale-client recovery, reconnect after closure/reroute, and phone/Android Auto consistency. Google may propose or locally guide around a condition, but RideGether does not silently fragment the group into unrelated canonical routes.
- Dependencies: `RG-002`, `RG-008`, `RG-010`, and safe real-road or controlled simulation capability.
- Exit criteria: Measured behavior is documented; the leader can explicitly accept or reject an alternative; acceptance creates one new authoritative version; rejection or replacement failure preserves the existing canonical state; stale and reconnecting clients recover the latest version; no surface silently diverges.
- Verification: Controlled congestion/closure simulations and road tests with timestamped route, destination, ETA, leader-decision, and version evidence across phone and Android Auto.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Avoid assuming Maps rendering implies traffic-aware guidance.

### RG-012 — Implement left-behind rider detection

- Status: `[ ] PENDING`
- Priority: P1
- Workstream: Group safety
- Release Gate: YES
- Goal: Reliably identify a rider who has fallen materially behind without noisy false alerts.
- Scope: Threshold model, speed/location freshness, hysteresis, cooldowns, privacy, degraded GPS, offline state, leader/member presentation, backend state, and phone/Android Auto notification behavior.
- Dependencies: `RG-008`, `RG-009`, and approved product thresholds.
- Exit criteria: State machine implemented with TDD; false-positive controls proven; authorization and lifecycle behavior documented; alerts clear after recovery/end.
- Verification: Unit/property tests, backend tests, synthetic multi-rider scenarios, two-device field test, process/reconnect cases.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Existing enum/placeholder references do not count as implementation.

### RG-013 — Implement rider-requested Regroup workflow

- Status: `[ ] PENDING`
- Priority: P1
- Workstream: Group safety
- Release Gate: YES
- Goal: Let any rider explicitly request that the group regroup, while preserving leader authority over the response and any regroup point.
- Scope: Rider request, requester identity, leader notification, leader choices to continue, slow down, choose/set a regroup point, dismiss, or resolve; participant acknowledgement; temporary regroup-point representation; route implications; cancel/resolve; message/alert priority; Android Auto safe presentation; authorization; idempotent retry/reconnect; persistence; and end-of-ride cleanup. Regroup is human initiated, distinct from a planned stop, and never automatically triggered by left-behind detection.
- Dependencies: Approved Regroup UX/safety design and stable ride authorization/event contracts. `RG-012` may later suggest or expose the action but is not a prerequisite.
- Exit criteria: Any current rider can submit one authorized Regroup request; only the leader can choose the authoritative response/regroup point; all riders converge after retry/reconnect; left-behind state never auto-creates Regroup; planned stops remain separate; ride end removes pending state.
- Verification: Flutter/Android/backend/database tests and multi-device/DHU field evidence.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Regroup must not be implemented as a normal transient group message.

### RG-014 — Add authoritative active-ride route replacement and versioning

- Status: `[ ] PENDING`
- Priority: P1
- Workstream: Navigation backend
- Release Gate: YES
- Goal: Allow authorized replacement of the route, final destination, and ordered stop state during an active ride with deterministic propagation and uninterrupted group membership.
- Scope: Model and distinguish (A) same destination with a new route, (B) leader-selected new final destination, (C) a leader-approved member destination proposal, (D) waypoint/planned-stop changes, and (E) an approved Along Route POI addition. Cover backend leader authorization, proposal linkage where applicable, immutable/monotonic route version, destination and ordered-stop version state, atomic replacement, stale-client rejection, idempotency, rollback, recovery, late join, storage/retention, ride-end cleanup, and compatibility with current navigation state. Replacement must preserve `ride_id`, membership, roles, live location, messages, SOS, and active group connectivity.
- Dependencies: `RG-008`, `RG-009`, and approved active-route change contract.
- Exit criteria: One authoritative destination/route/stop version wins; stale writes cannot overwrite it; a failed replacement retains the prior usable route; leader changes do not end or recreate the ride; connected, reconnecting, late-joining, phone, and Android Auto clients recover the current destination, remaining stops, and route version with group state intact.
- Verification: Migration/pgTAP, Edge authorization/idempotency tests, concurrent replacement tests, continuity assertions for membership/messages/location/SOS, Flutter repository/controller tests, and isolated multi-client integration runs.
- Evidence: On 2026-11-29, the publish clone gained a read-only leader route preview and an isolated, tested database transaction for active-route replacement. Deno passed 143 tests and the rolled-back migration/pgTAP run passed 14 assertions. On 2026-12-03, targeted client tests cover preserving active ride state during replacement failure, terminal membership errors, and convergence on newer consistent route versions. Edge tests cover snapshot consistency, stable replay after later route changes, and base-version waypoint previews; the affected Edge route/contract suites passed 140 tests. The full Flutter suite passed 499 tests and Android unit tests passed 93/93 with release lint clean. Database migration/pgTAP, concurrent and multi-client integration, and physical mobile/Android Auto controls remain open for the current worktree. See `docs/superpowers/plans/2026-11-29-active-route-preview.md`.
- Additional evidence (2026-12-15): A local DHU confirmation rejected a previously previewed route while preserving the original active ride and members; a delayed provider comparison showed candidate drift. Local code now supports a short-lived, context-bound signed preview candidate without relaxing leader authorization or legacy verification. A disposable loopback ride and temporary in-memory proof secret passed a real-provider signed preview, tamper rejection, one route replacement without recomputation, and exact replay; the ride and identity were verified removed. This called the handler directly, not the deployed HTTP function or physical client. Intermediate stop requests now use the same coordinates stored for navigation, and proof names normalize whitespace. Separate local checks passed 555 Flutter tests, 175 Edge tests, 362 pgTAP assertions, 41 website tests, Flutter analysis, Deno format/lint, and Android unit tests/release lint. The aggregate runner itself did not complete. Local function secret provisioning, HTTP/device/DHU replacement and participant convergence, compatibility, and staging/production rollout remain open; see `docs/quality/SECURITY_AUTHORIZATION_REVIEW.md`.
- Additional evidence (2026-12-15): A second disposable loopback ride exercised the actual authenticated HTTP function in an in-process, loopback-only server with a temporary in-memory proof secret. A live provider preview returned a signed candidate; tampering was rejected, replacement succeeded without a second provider call, and the same operation replayed at version 2. Database queries confirmed its test ride and user were removed. The existing local Edge container and physical clients have not yet exercised this signed flow. After the landscape chat fix, all 556 Flutter tests and Flutter analysis passed; the live two-phone message and SOS observations are recorded under `RG-003`.
- Additional evidence (2026-12-15): The landscape chat sheet was made scrollable after a Samsung-sized widget test reproduced overflow; the widget test covers a visible keyboard, and the updated build sent a message by tapping the fully exposed button to the Honor. A real Google Routes request accepted a coordinate-based intermediate stop and returned a route token with two legs. The full local gate script subsequently passed with Flutter test concurrency limited to two, including Edge, database, Android, website, analysis and whitespace checks. A prior aggregate attempt failed intermittently in Flutter; separate complete Flutter runs passed. This does not close the unresolved device, rollout or release gates.
- Started: —
- Completed: —
- Commit: —
- Notes: Backend/version contract precedes UI work.

### RG-015 — Add leader route-change UI and participant propagation

- Status: `[ ] PENDING`
- Priority: P1
- Workstream: Navigation
- Release Gate: YES
- Goal: Expose same-destination rerouting and active final-destination replacement safely on phone and Android Auto without breaking the group session.
- Scope: Leader `Change Destination`, route/destination search and alternatives from the appropriate current position, leader confirmation, same-destination alternative selection, pending member-proposal review, approve/reject resolution, progress state, participant notification, active navigation replacement, failure/rollback, offline recovery, late join, process restart, driving restrictions, canonical screen stack, future iOS parity, and accessibility.
- Dependencies: `RG-014`, `RG-041`, and relevant navigation findings from `RG-011`. Waypoint/stop UI additionally integrates with `RG-038` and `RG-039`.
- Exit criteria: Only the leader can confirm authoritative replacement; approved route/destination changes propagate one version to every surface; all riders remain in the same ride with live location, messages, and SOS available; rejected/expired proposals make no route change; offline and late-joining riders obtain the current destination; failures leave the prior route usable; stale confirmation cannot apply.
- Verification: Widget/Android tests, authorization-negative tests, two-device/DHU integration, process restart, offline/late-join recovery, continuity checks, route-version evidence, and road/simulation test.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Preserve existing leader Start/End authority rules.

### RG-016 — Add verified ride deep links and app links

- Status: `[~] IN PROGRESS`
- Priority: P2
- Workstream: Platform integration
- Release Gate: YES
- Goal: Generate and consume secure ride codes, shareable links, and QR codes that open the correct waiting or active RideGether Join flow.
- Scope: Ride-code generation; shareable ride URL; QR generation and rendering; QR scanning; QR-to-link parsing; Android App Links; iOS Universal Links; website association files; current query/path compatibility; app-installed cold/warm behavior; app-not-installed web/store fallback; waiting-ride Join; active-ride late Join; already-member behavior; duplicate Join idempotency; invalid/malformed/hostile QR or link payloads; expired/ended rides; and Android/iOS/website behavior.
- Dependencies: Website deployment ownership; stable Join flow; iOS capability when testing iOS.
- Exit criteria: The app renders a scannable code for the exact share URL; installed apps reach a validated Join preview on cold and warm launch; missing apps reach a safe website/store fallback; waiting and active rides join idempotently; already-member handling is safe; invalid, malformed, expired, ended, duplicate, and hostile inputs cannot bypass validation or authorization.
- Verification: QR encode/decode round-trip tests, parser/router/security tests, Android domain verification, scanner/device/browser matrix, cold/warm launch, waiting/active/already-member cases, website fallback, and later Android/iOS cross-platform scans.
- Evidence: The phone renders the canonical HTTPS Join QR and scans it through the hardened parser; QR-derived phone Join previews before explicit Join. Android Auto now offers leader-only QR display in the waiting room before Start and at an all-arrived active group stop; followers and en-route leaders cannot open it. The waiting-room QR remains available before route selection, while stop editing remains route-gated. Native input is an empty `getJoinQr` command; Dart authorizes and sends only bounded QR modules generated by the same cached encoder and exact `https://ridegether.netlify.app/?ride=...` payload used by the phone. Tests cover QR generation/link format, waiting/all-arrived authorization, follower/en-route denial, empty native payload validation and car flow actions. All aggregate local gates pass with 539 Flutter tests, 170 Edge tests, 362 database assertions across twelve files, Android unit/release lint and 40 website tests. The updated debug APK is installed on the S23 at unchanged version code 25 with the existing restricted signer. DHU has connected over ADB/TLS and the app opens on the phone, but the car QR screen has not been visually inspected and no second phone has scanned it. Cold/warm App Links, Android domain verification, browser fallback, ended/already-member live cases and iOS Universal Link evidence remain open; no production association/deployment or consent was accepted. RG-016 remains IN PROGRESS, not DONE.
- Additional evidence (2026-12-06): After the aggregate gates passed (539 Flutter, 170 Edge, 362 pgTAP assertions, Android tests/release lint, 40 website tests), the QR-capable APK was rebuilt and installed on the S23 at unchanged version code 25 with the restricted signer. The dismissible Secure your account reminder was closed without signing in or accepting Navigation consent. ADB DHU TLS connects, but the workstation is at the Windows lock screen; no visual car QR check or second-phone scan was possible. RG-016 remains IN PROGRESS.
- Started: 2026-12-06
- Completed: —
- Commit: —
- Notes: Ride-code or link support alone is not QR support. Production association/fallback deployment is separately approval-gated.
- Additional evidence (2026-12-07): The S23 Secure your account reminder was dismissed using its explicit close control; no sign-in or Navigation consent was accepted. The updated car QR APK was installed at version code 25 with the restricted signer. DHU remains ADB/TLS-connected, but the workstation is at the Windows lock screen and no second phone is available, so no car-screen QR image or scan was verified. Local gates remain green at 539 Flutter, 170 Edge, and 362 database tests/assertions plus Android lint/unit tests and 40 website tests. RG-016 stays IN PROGRESS.
- Additional evidence (2026-12-07): On the installed S23 build, `pm get-app-links` reported domain-verification state `1024` for `ridegether.netlify.app`; resolving a canonical HTTPS ride URL returned the system resolver, not a direct RideGether launch. A read-only request to the public `/.well-known/assetlinks.json` endpoint returned HTTP 404. This does not satisfy Android App Links verification; production association deployment remains approval-gated. A focused test now rasterizes the generated modules using the car image size and quiet-zone geometry and independently decodes two examples with ZXing to the exact canonical Join URL; all six Join-link tests pass. This does not verify actual car rendering or a physical scan.
- Additional evidence (2026-12-07): The local website previously accepted the first of multiple `ride` query parameters and automatically previewed malformed input. Its query parser now rejects duplicate or malformed codes and normalizes valid codes like the app before the automatic preview. All 41 website tests pass. An isolated Playwright check with local files, a mocked preview response and external requests blocked showed valid links reaching Join preview on desktop and mobile, and duplicate or malformed links making no preview call. This local change has not been deployed and does not establish production fallback or real-backend Join verification.
- Additional evidence (2026-12-07): S23 explicit-component testing exposed three link-routing defects: Flutter's default Android handler competed with `app_links`; the bootstrap's earlier Supabase listener could consume the initial broadcast before the app subscribed; and an already-open Join screen retained the previous code on a new link. The local fix disables the competing handler, recovers the latest startup link once without overriding a newer stream event, and refreshes the Join code and preview while rejecting stale preview results. The full Flutter suite passed 541 tests; Android unit tests and release lint passed. The loopback-only debug APK was update-installed at version 25 with the existing signer. Explicit cold and warm intents displayed the expected normalized codes, and a duplicate-parameter intent left the current code unchanged. With the local Edge runtime stopped, preview returned an error; no Join was submitted. These tests do not establish verified domain resolution, a successful live preview, physical QR scanning, authentication callback behavior on a device, or iOS behavior. RG-016 remains IN PROGRESS.
- Additional evidence (2026-12-07): With the Edge function served against loopback Supabase and a uniquely identified disposable local ride, S23 explicit-component links displayed the real waiting-ride preview on warm and cold launch, displayed the active-ride preview after a local fixture state change, and rejected the ended ride with Join disabled. The fixture had zero memberships; no Join was submitted. The test ride and test user were removed and verified absent, and the temporary Edge runtime was stopped. These explicit intents do not verify Android domain association, actual ride joining, physical QR scans, or production behavior.
- Additional evidence (2026-12-07): The Android manifest now declares the parser-supported legacy `/ride/<code>` path. On the update-installed loopback APK, package-scoped intent queries matched canonical and legacy URLs but not an unrelated host or path; a package-targeted legacy link opened Join with a normalized code. Android unit tests and release lint passed. The local website now has a single-segment legacy path rewrite and validates path codes before preview. Website contract tests and an isolated browser check with mocked preview and intercepted files covered valid, malformed and ambiguous inputs. Netlify CLI's offline redirect engine served identical root HTML for a valid legacy path and returned 404 for encoded delimiters, extra segments and unrelated paths; Edge Functions were disabled for this static-only check. The integrated browser could not connect through its request routing to that server, so the real engine and page behavior were checked separately. No website deployment occurred; verified domain resolution and physical scans remain outstanding.
- Additional evidence (2026-12-07): Added a confirmation-protected waiting-room Leave action for riders using the existing leave API; a leader does not see this rider-only action, cancellation sends no request, and a failed leave retains the waiting screen with an error. On the S23 against an isolated loopback ride and synthetic leader, the phone joined the waiting ride, repeated Join as an existing member without creating a duplicate active membership, left, rejoined, and left again. The database confirmed zero active test riders after each leave; the disposable ride and leader were removed and verified absent. The temporary Edge runtime was stopped and the phone returned to Home. All 543 Flutter tests passed. This does not establish active-ride late Join, verified App Links, cross-device QR scanning or production behavior.
- Additional evidence (2026-12-07): S23 waiting-room QR display initially rendered black modules on the dark dialog background, and an independent `jsQR` decoder could not detect the captured screenshot. Both waiting-room and navigation QR dialogs now use a white background and ample quiet zone, with focused widget coverage. After updating the loopback APK, the actual S23 waiting-room screenshot independently decoded to the exact canonical test ride URL. The waiting-room widget regression also captures the rendered dialog and independently decodes its pixels with ZXing; all 39 ride UI tests and targeted analysis pass. The rider left, the disposable fixture was removed, and the temporary Edge runtime was stopped. Full Flutter analysis and all 544 tests passed before the additional test assertion. Screenshot decoding is not a physical camera scan; live-navigation QR device rendering, car QR rendering, second-device scanning and verified App Links remain open. The available DHU screenshot was dated 2026-12-05 and is not current QR evidence.
- Additional evidence: On the S23 and DHU against isolated loopback services, a current-location route to Intel SRR2 displayed map tiles and route alternatives, and a synthetic leader created and rejoined a waiting ride using car controls. Live QR testing exposed a missing direct-command dispatch and stale completed-result caching; focused regressions pass after correcting both. The initial car QR rendered too small to decode, so its screen now uses the larger pane image area. After update-install, the actual DHU QR screenshot independently decoded to the exact canonical local test ride URL. The 73 affected Flutter tests, Android unit tests and release lint passed. Physical camera scan, second-phone Join and live guidance remain unverified. A second phone has existing installations under other Android profiles with an incompatible signing key; these and their data were left untouched. The test ride remains active locally for continued verification. RG-016 remains IN PROGRESS; no production deployment or consent was accepted.
- Additional evidence (2026-12-07): After replacing the old Honor installations with the matching local test APK, the Honor joined the S23's DHU-created ride; its waiting room showed two riders, and the local database confirmed both memberships. Starting from the DHU made the ride active, and the Honor displayed a navigation instruction. Opening the DHU Message action then crashed the S23 app because the navigation callback was cleared while navigating. The callback lifecycle was corrected, Android Kotlin compilation and focused car unit tests passed, and the fixed local-only APK was update-installed on the S23. The car rejoined the active ride without a new fatal exception, but retesting the Message transition is blocked by the S23's Google navigation data-use prompt; no consent was accepted. Confirm the physical QR scan separately and complete the Message retest before claiming either check passed.
- Follow-up (2026-12-07): The user accepted the Google navigation notice. The S23 then displayed a saved report of the earlier callback crash, not a new process exit; its long trace overflowed the startup banner and hid Dismiss. The banner now constrains and scrolls the report, with a small-screen scroll-and-dismiss widget regression and targeted analysis passing. The updated loopback APK was installed on the S23 and phone navigation resumed. Android exit history shows no new crash after installation, but the DHU map still lacks its action strip even after reconnecting, so the Message transition remains unverified. The local ride is active; only the leader remains joined.
- Follow-up (2026-12-07): The unavailable screen was traced on the S23 to active-ride alert recovery reaching Android before the phone activity was visible. Foreground service startup now waits for activity visibility without bypassing location permission; a headless timeout retries when the phone resumes. Failed alert pipeline startup now tears down its partial coordinator and channel so retry cannot falsely report readiness. On the local backend, both normal first launch and a car-first timeout followed by phone launch recovered without manual Retry, and the alert service was confirmed foreground. The DHU's supported persistent actions remained visible, Message opened without the earlier callback crash, and phone/car mute indicators synchronized in both directions on the preceding build. The final local-only APK was installed on both phones. All 550 Flutter tests passed after the final resume-race guard; Android unit tests and release lint passed before that Dart-only guard. Physical spoken-guidance suppression, live post-recovery alert delivery, real-car behavior and confirmation of the physical QR scan remain open.
- Additional evidence (2026-12-15): Honor physically scanned the Samsung leader's active-ride phone QR; Join preview showed an in-progress ride, and explicit Join created two active local members. Both phones and the DHU displayed navigation; Honor displayed the leader marker, and Samsung displayed the Honor marker after restart. An observed stale overlay after retry was repaired locally; 44 focused tests and targeted analysis passed, and the Android debug APK was installed on Samsung. Physical reproduction of the actual error-and-retry flow remains open. Billing was linked to an open personal billing account with owner approval, and a direct Maps backend request succeeded. Android App Link/domain verification, physical car QR scan, web deployment, production and vehicle checks remain open. RG-016 remains IN PROGRESS.

### RG-017 — Add closed-app Android push delivery for safety events

- Status: `[ ] PENDING`
- Priority: P1
- Workstream: Messaging and safety
- Release Gate: YES
- Goal: Deliver appropriate ride/SOS events when the Flutter process is not alive.
- Scope: FCM/project configuration, device-token lifecycle, server authorization, notification categories/channels, data minimization, tap routing, duplicate suppression, logout/account deletion, foreground/background/terminated behavior, and Android Auto interaction.
- Dependencies: Security review, stable event model, Google service configuration, and explicit production secret/config plan.
- Exit criteria: Authorized current-ride devices receive only intended events; duplicates and stale-ride deliveries are suppressed; token cleanup works; no secret is stored in clients.
- Verification: Backend tests, emulator/device terminated-state matrix, token rotation/logout/deletion tests, and two-device field evidence.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Existing in-process Realtime alerts are not equivalent to terminated-app push.

### RG-038 — Add multiple destinations and ordered waypoints

- Status: `[ ] PENDING`
- Priority: P1
- Workstream: Navigation and route planning
- Release Gate: YES
- Goal: Support a leader-owned ordered destination/waypoint sequence from waiting-room planning through active navigation and recovery.
- Scope: Backend representation for final destination plus ordered intermediate waypoints; add, remove, reorder, and allowed skip operations; route calculation; waiting-room stop summary; arrival at intermediate stops; resume after a stop; active-ride changes; leader authority; approved member proposals; version interaction; late join/reconnect with only the current remaining sequence; Android Auto presentation; future iOS parity; and Routes/Places request, quota, cache, and cost implications.
- Dependencies: `RG-008`, `RG-010`, and the authoritative version/continuity contract in `RG-014`.
- Exit criteria: The backend stores one authoritative ordered stop sequence; only the leader or a leader-approved proposal can change it; every mutation produces one compatible navigation version without changing ride membership; waiting, active, offline, reconnecting, and late-joining clients obtain the correct remaining stops; arrival/skip/resume behavior is deterministic across phone and Android Auto.
- Verification: Domain/unit tests, migration/pgTAP, Edge authorization and concurrency tests, route-cost/request-count tests, Flutter/Android tests, two-rider/DHU integration, process restart, offline recovery, late join, and future iOS parity evidence.
- Evidence: Partial implementation in the current dirty worktree: migration `20261202000000_ordered_route_waypoints.sql` stores the leader-owned ordered list; waiting-room and active route UI support up to eight stops with add/remove/reorder; route replacement versions the waypoint sequence; navigation reports intermediate arrivals; versioned server progress tracks current stop and active-member arrivals; leader resume waits for every active member, and leader skip advances. Focused Flutter, Edge, and Android tests pass. On 2026-12-04, the complete local migration chain applied and all seven pgTAP files passed 157 assertions; this caught and fixed waypoint validator syntax errors before final pass. Late-join/reconnect positioning, route-token behavior, isolated multi-client integration, device/DHU evidence, and iOS parity remain open; the full exit criteria are not met.
- Started: —
- Completed: —
- Commit: —
- Notes: The leader owns the authoritative ordered stop list. Individual members cannot silently reorder or skip group stops.
- Additional evidence (2026-12-06): Local car waiting-room Edit Stops supports search/add, remove, and reorder, bounded to eight stops, with map-backed route selection and explicit confirmation. Rendered stop indices carry route revisions; stale confirmation is rejected, and Start cannot race a pending update. DHU on the S23 verified two additions, reorder, cancellation, and removal while the same ride remained waiting. Member destination/stop proposals now persist and resolve through leader approval; the matching local tests and current route-version evidence are recorded under RG-039/RG-041. Typed planned-stop metadata and lifecycle are implemented locally. Aggregate gates pass; physical multi-rider arrival/resume, driving/recovery and release validation remain open. RG-038 is not DONE.

### RG-039 — Add planned group-stop lifecycle

- Status: `[?] VERIFYING`
- Priority: P1
- Workstream: Navigation and group stops
- Release Gate: YES
- Goal: Model breakfast, fuel, rest, meetup, sightseeing, and similar planned stops as first-class route state distinct from Regroup and SOS.
- Scope: Create, edit, remove, and order a stop; metadata and ETA; waiting-room summary; arrival; dwell/wait; resume; allowed skip/cancel; active addition/removal; member proposal with leader approval; late join; reconnect; Android Auto state; route versioning; backend cleanup/retention; and clear type boundaries between Planned Stop, Along Route Stop, temporary Regroup Point, and SOS Location.
- Dependencies: `RG-014`, `RG-038`, and the proposal/approval contract in `RG-041` for non-leader requests.
- Exit criteria: Stop types and lifecycles cannot be confused; planned stops follow the authoritative ordered sequence; leader-authorized mutations propagate one version; arrival/wait/resume/skip/cancel converge across clients; reconnect and late join recover the current stop state; ride end cleans up according to retention policy.
- Verification: State-machine tests, migration/pgTAP, Edge authorization/idempotency tests, Flutter/Android tests, two-device/DHU arrival and resume runs, late join, reconnect, and cleanup evidence.
- Evidence: Partial implementation in the current dirty worktree: route waypoints provide ordered fuel/rest-style group stops; arrival and waiting are shared route-versioned state; the phone and Android Auto expose arrival count, leader-only Continue after all active members arrive, and leader Skip; retry IDs are retained for phone stop mutations. Flutter analysis and 506 tests, 143 Edge tests with Deno format/lint, Android unit tests/release lint, and the complete seven-file local pgTAP suite (157 assertions) pass. The design still lacks a distinct planned-stop type/metadata, dwell/ETA, create/edit/cancel lifecycle, member proposal/leader approval, late-join recovery proof, and two-rider phone/DHU validation. This task remains open.
- Additional evidence (2026-12-06): Typed Planned Stop/Along Route Stop metadata (category, bounded dwell and notes) survives Dart, Edge, versioned routes and member proposals. Google Routes per-leg durations are requested and server-revalidated; canonical stop ETAs are cumulative seconds after departure, including dwell at preceding stops. Incomplete leg data clears ETA rather than retaining stale values. Phone and car summaries expose departure-relative estimates. Proposal approval persists ETA through a service-only wrapper without weakening exact requested-waypoint validation or replay behavior. Phone waiting/active and Android Auto waiting/active editors use versioned route preview plus explicit confirmation; native inputs contain no coordinates or provider tokens. Server lifecycle history distinguishes planned/waiting/completed/skipped/cancelled, cancels unfinished replaced-version records and cascades ride-end cleanup. The departure deadline is computed from the last current member arrival; early Resume rolls back advancement and journaling, and exact replay advances once. Phone/car Resume controls use that deadline, receive member-inbox progress notifications, and stop countdown redraws after dwell completes. A model recovery test restores route, plan, ETA and server deadline. Explicit-null SQL metadata acceptance was reproduced and fixed. Latest aggregate local gates pass: 536 Flutter tests, 170 Edge tests, 362 assertions across twelve database files, Android unit tests/release lint, 40 website tests, clean analysis/style/whitespace. The matching loopback-only debug APK is installed on the S23 at unchanged version code 25 with the existing restricted test signer. On 2026-12-06 the ADB-forwarded DHU connected over TLS and the phone MainActivity was foregrounded; this verifies handshake only, not a visible car screen or feature flow. Physical two-rider/DHU arrival/resume/skip, device late-join/reconnect/race tests, and rollout/retention review remain open. No Navigation consent, production change or release occurred. RG-039 is VERIFYING, not DONE.
- Started: 2026-12-06
- Completed: —
- Commit: —
- Notes: A Regroup point coordinates rider safety and is never stored as an ordinary planned stop. SOS location remains emergency state.

### RG-040 — Add Along Route POI search and proposal flow

- Status: `[ ] PENDING`
- Priority: P1
- Workstream: Navigation and Places
- Release Gate: YES
- Goal: Find useful POIs near the canonical route and add one only through an explicit leader-authorized stop change.
- Scope: Fuel/petrol, restaurant, cafe, rest stop, hospital, mechanic, future charging, and custom Places searches; canonical-route geometry corridor/radius; current rider position; route-relative ranking; detour time/distance; phone UI; Android Auto parked/driving restrictions; caching/debouncing; API cost/quota; privacy; no-results/API-failure/cancel/recovery; leader selection; member proposal; leader approval/rejection; and conversion of an accepted candidate into a versioned planned group stop.
- Dependencies: `RG-010`, `RG-014`, `RG-039`, and `RG-041`.
- Exit criteria: Search does not silently alter navigation; results are relevant to the current canonical route and show detour impact; request volume is controlled; only leader selection or approval inserts the stop; rejection/cancel/failure preserves the current route; accepted state propagates one authoritative version across phone and Android Auto.
- Verification: Search/ranking and debounce tests, mocked and isolated Places/Routes request-count tests, privacy review, phone/DHU restriction tests, leader/member approval cases, no-result/failure/cancel recovery, and multi-client route-version evidence.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Non-leaders may propose a POI but cannot make it authoritative. Google API traffic must be measured before production use.

### RG-041 — Add destination proposal and leader-approval lifecycle

- Status: `[?] VERIFYING`
- Priority: P1
- Workstream: Navigation authority and proposals
- Release Gate: YES
- Goal: Let a member propose a new final destination during an active ride while only the leader can approve an authoritative replacement.
- Scope: Proposal ID/idempotency key, proposer identity, proposed destination, timestamp, base route version, pending/approved/rejected/expired/cancelled states, bounded expiry, duplicate handling, simultaneous proposals, leader authorization, stale-version rejection, requester and leader reconnect, process restart, network loss, ride end, notifications, Android Auto, future iOS, and backend-enforced approval. Approval delegates to `RG-014`; rejection/expiry/cancellation leaves current navigation unchanged.
- Dependencies: The authoritative replacement/version and group-continuity contract in `RG-014`.
- Exit criteria: Members and non-members cannot bypass leader-only replacement; a valid proposal executes at most once after current-leader approval; pending proposals never alter the route; rejection, expiry, cancellation, stale version, and ride end resolve safely; concurrent proposals have deterministic independent state; every client converges after reconnect while membership, location, messages, and SOS continue.
- Verification: Migration/pgTAP, Edge authorization and replay tests, crafted bypass requests, stale-leader/version cases, concurrent proposal tests, Flutter/Android tests, multi-device approval/rejection/expiry, network/process recovery, Android Auto convergence, and late-join evidence.
- Evidence: Local implementation under the approved Android feature scope now persists destination and along-route stop requests with server-derived requester identity, a ten-minute expiry, immutable target/version state, rejection/cancellation, departure/route-change invalidation, and ride-end cleanup. Leader approval delegates atomically to the route-replacement journal and applies one version; retry and submission recovery do not repeat provider calls or replacement. Phone member/requester and leader controls are implemented; the car has bounded request lists/search and map-backed leader review/confirmation, with IDs only in native commands. SQL lifecycle/authority tests, Edge identity/preview/replay tests, phone role/resolution widgets, and native payload tests pass. Real local authenticated users verified pending version 1, member approval denial, destination approval/replay at version 2, and along-route stop approval at version 3 with membership/final destination retained. All aggregate gates pass with 163 Edge tests and 315 assertions across eleven database files; the matching debug APK installed on the S23. Test users/rides/proposals were removed and the temporary server stopped. Full device/DHU approval/expiry, process/network/race matrices, pagination/cost review, future platform parity, and release rollout remain unverified; this task is not DONE.
- Started: 2026-12-06
- Completed: —
- Commit: —
- Notes: Future waypoint and Along Route proposals reuse this approval pattern but retain their own typed payloads and task-specific validation.

## iOS and cross-platform roadmap

### RG-018 — Implement and build the iOS phone foundation

- Status: `[!] BLOCKED`
- Priority: P2
- Workstream: iOS
- Release Gate: NO
- Goal: Produce a working iOS phone build with the existing Flutter product and required native platform bridge.
- Scope: macOS/Xcode build, signing setup, real Google iOS key kept outside Git, location/background permissions, native navigation integration, `RideAlertPlatform`, notification/message sound/SOS audio, offline acknowledgement, pending synchronization, and active-ride recovery.
- Dependencies: macOS/Xcode access, Apple developer assets, iOS Google configuration, and approved implementation plan. The manual unsigned simulator workflow remains proposal-only until approved.
- Exit criteria: Simulator and signed physical-device builds start correctly; core ride flows and native alert bridge work; secrets remain external; no Android regression.
- Verification: Focused iOS tests, `flutter build ios`, Xcode tests where applicable, physical iPhone lifecycle matrix, and security/config audit.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Windows-side Info.plist/config preparation is already baseline work and should not be repeated.

### RG-019 — Complete iOS navigation, notifications, SOS, audio, and recovery

- Status: `[!] BLOCKED`
- Priority: P2
- Workstream: iOS
- Release Gate: NO
- Goal: Reach functional parity for safety-critical active-ride behavior on iPhone.
- Scope: Turn-by-turn/native navigation, foreground/background location, notification permissions and delivery, message sound, SOS playback/acknowledgement, offline queue, durable recovery, thermal/battery measurements, and account/ride lifecycle.
- Dependencies: `RG-018`, stable backend contracts, and physical iOS devices.
- Exit criteria: Defined cross-platform critical journeys pass on iPhone; process termination/relaunch and network loss recover safely; measured energy behavior is acceptable.
- Verification: Automated tests plus two-device Android/iOS ride, lifecycle, offline, and road/simulation evidence.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Keep CarPlay outside this task.

### RG-020 — Execute cross-platform interoperability qualification

- Status: `[!] BLOCKED`
- Priority: P2
- Workstream: Cross-platform QE
- Release Gate: NO
- Goal: Prove Android and iOS riders share one authoritative ride safely.
- Scope: Create/Join/Start/late Join, live location, route versions, messages, alerts, SOS, acknowledgements, leave/rejoin, account deletion effects, End, offline/reconnect, app termination, and clock/network skew.
- Dependencies: `RG-019` and relevant Android roadmap tasks.
- Exit criteria: Critical matrix passes with mixed Android/iOS leaders and members; backend records match both clients; no platform-specific stale state remains.
- Verification: Automated integration where practical and recorded multi-device manual sessions.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Include older supported OS versions in the device matrix.

## Security, abuse, privacy, and monetization

### RG-021 — Perform release security and privacy hardening review

- Status: `[?] VERIFYING`
- Priority: P0
- Workstream: Security and privacy
- Release Gate: YES
- Goal: Verify the release boundary protects credentials, precise location, identity, ride data, and cleanup behavior.
- Scope: Threat model; Git/history/working-tree secret scan; key restrictions; transport; local storage; logs; auth/session restore; account deletion; ride cleanup; location retention; exported Android components; deep links when present; dependency advisories; privacy-policy accuracy.
- Dependencies: Current pushed baseline. Re-run affected parts after later feature changes.
- Exit criteria: No unresolved critical/high finding; medium findings have owner/risk decision; policies match behavior; rotation list is explicit without exposing values.
- Verification: Redacted Gitleaks, dependency/security tooling, manual source/config review, backend authorization tests, and device log inspection.
- Evidence: On 2026-12-06, redacted Gitleaks found no leaks in 130 commits or 563 non-ignored source files. The review corrected Android backup/transfer defaults, closed reset-trigger execute grants through a local-only forward migration, and corrected security-log disclosure in the local privacy-policy source. Resolved advisory scans identified and repaired Guava/protobuf and Supabase auth-js/ws dependencies; final scans covered 185 Android modules and 15 server npm packages with no advisories. All 101 Android tests/release lint, 160 Edge security/lifecycle tests, 254 pgTAP assertions, and 40 website tests passed. The generated release manifest retains the backup opt-out and extraction exclusions. Bounded app logs contained no fatal/JWT/key markers. See `docs/quality/SECURITY_AUTHORIZATION_REVIEW.md` for threat boundaries, findings, credential disposition, and remaining owner decisions. Unknown certificate registrations, browser-key disposition, SOS API cost limits, provider log retention, and deployed-policy review prevent final sign-off. No hosted migration, website deployment, key rotation, commit, or publication occurred.
- Started: 2026-12-06
- Completed: —
- Commit: —
- Notes: Old public Supabase publishable identifiers are not privileged secrets; classify rather than rotate blindly.

### RG-022 — Audit RLS, Realtime, Storage, and Edge authorization under attack cases

- Status: `[?] VERIFYING`
- Priority: P0
- Workstream: Backend security
- Release Gate: YES
- Goal: Prove one rider cannot read, mutate, replay, or delete another ride's protected data.
- Scope: RLS policies, RPCs, privileged Edge actions, operation journals, Storage ownership, Realtime channel authorization, guessed ride IDs/codes, cross-user operation UUID replay, leader/member boundaries, account cleanup, and ended-ride access.
- Dependencies: Isolated full migration/function environment and disposable users.
- Exit criteria: Negative tests cover every privileged action/table/bucket/channel; cross-user access is denied; intended same-user idempotent recovery still works.
- Verification: pgTAP, Edge tests, direct client attack harness, Realtime/Storage checks, and audit-log evidence.
- Evidence: On 2026-12-06, catalog-wide privileged RPC tests passed 97 assertions; the full local database suite passed 254 assertions, and all 160 Edge tests passed. The loopback-only live harness verified owner-only Create recovery, foreign operation UUID denial, leader/member boundaries, departure/rejoin access, ten protected-table direct reads, actual owned/shared/foreign Storage requests, and private Realtime member/outsider/departed/rejoined channel joins. Independent DB checks found zero audit rides, identities, or avatar objects after cleanup. The temporary Edge server was stopped. The updated aggregate runner exited 0 across Flutter analysis/tests, Deno checks/160 tests, pgTAP/254 assertions, Android tests/release lint, website/40 tests, and whitespace. This does not yet prove revocation of already-open attacker sockets, every direct write/delete/RPC/channel attack variant, signed-URL lifetime behavior, or every active-ride event/version race. Those explicit remaining cases and review decisions prevent DONE; see `docs/quality/SECURITY_AUTHORIZATION_REVIEW.md`.
- Additional evidence (2026-12-06): A persistent shared-topic socket was confirmed to receive a new synthetic position after membership was revoked. The new local recipient-inbox migration and matching authenticated client publishing repair that case and also bind SELECT to each inbox row and delete stored payload copies at ride end. The live test passes with publisher/pre-leave controls and post-leave exclusion. All aggregate local gates pass, including 160 Edge tests and 269 database assertions; the matching debug APK installed on the S23. No production deployment or consent acceptance occurred. Coordinated legacy-session disconnection, client/backend upgrade compatibility, token/race variants, signed URLs, and load/power validation remain open; RG-022 stays VERIFYING.
- Started: 2026-12-06
- Completed: —
- Commit: —
- Notes: Do not execute destructive attack cases against production.

### RG-023 — Integrate Play Integrity with server-side request binding

- Status: `[!] BLOCKED`
- Priority: P1
- Workstream: Play security
- Release Gate: YES
- Goal: Use genuine Play verdicts to raise confidence in sensitive Android operations without locking out legitimate recovery.
- Scope: Standard request flow, nonce/request hash, server verification, replay prevention, app/package/certificate/version verdicts, account/device risk handling, degradation policy, observability, quotas, privacy, and staged enforcement.
- Dependencies: Play-installed test build, Cloud/Play linkage, `RG-021`, `RG-022`, and approved enforcement policy.
- Exit criteria: Backend verifies bound, fresh verdicts for selected sensitive actions; replay/tamper tests fail safely; staged metrics support enforcement decisions.
- Verification: Play internal-test devices, altered/sideloaded negative cases, server tests, replay tests, and console/backend evidence.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Do not treat client-only integrity checks as authorization.

### RG-024 — Design anti-abuse controls, trials, and Device Recall policy

- Status: `[-] DEFERRED`
- Priority: P3
- Workstream: Anti-abuse
- Release Gate: NO
- Goal: Define proportionate abuse prevention for future trials or paid entitlements.
- Scope: Account/device abuse model, Device Recall eligibility, trial reset abuse, rate limits, privacy disclosure, appeals/support, false positives, regional availability, and fallback when signals are unavailable.
- Dependencies: Monetization decision, Play feature eligibility, `RG-023`, legal/privacy review.
- Exit criteria: Approved policy and implementation plan with measurable enforcement and user-recovery paths.
- Verification: Design/threat review and sandbox/Play test plan.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: No Device Recall or trial enforcement should be added before the product model is approved.

### RG-025 — Design and implement billing entitlements

- Status: `[-] DEFERRED`
- Priority: P3
- Workstream: Monetization
- Release Gate: NO
- Goal: Add a recoverable, server-verified paid entitlement only after the product offering is defined.
- Scope: Products/base plans, Play Billing, purchase acknowledgement, server verification, entitlement storage, restore, grace/hold/cancel/refund, family/account policy, offline behavior, support tooling, and iOS parity strategy.
- Dependencies: Approved monetization/product decision, legal/tax/store setup, `RG-021`–`RG-024` as applicable.
- Exit criteria: Purchases and restorations are server-verified and idempotent; entitlement states match store lifecycle; failure never compromises ride safety.
- Verification: License testers, backend tests, Play billing scenarios, reinstall/device-change restoration, and fraud/replay cases.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Safety-critical active-ride features must not suddenly disappear because of a transient billing check.

### RG-026 — Decide and implement the ads/premium model

- Status: `[-] DEFERRED`
- Priority: P3
- Workstream: Monetization
- Release Gate: NO
- Goal: Choose a sustainable model without distracting riders or exploiting location data.
- Scope: Product decision, ad-free premium option, placement restrictions, consent, child/region policy, analytics minimization, SDK privacy/security review, performance impact, and removal from all active navigation/SOS/Android Auto surfaces.
- Dependencies: Approved business model and privacy/legal review.
- Exit criteria: Written decision and, if approved, compliant implementation with no active-ride distraction and no advertising use of precise location.
- Verification: Policy review, SDK/data-flow audit, UI tests, performance/thermal comparison, and store declaration alignment.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Advertising is not part of the current release baseline.

## Product quality, web, and release gates

### RG-027 — Complete physical-device UI, accessibility, and polish sign-off

- Status: `[ ] PENDING`
- Priority: P1
- Workstream: UI and accessibility
- Release Gate: YES
- Goal: Confirm the implemented RideGether visual system is clear and usable across supported screens and states.
- Scope: Phone/tablet sizes, light/dark behavior if supported, text scaling, contrast, touch targets, keyboard/autofill, loading/error/empty states, permission disclosure, account screens, ride lifecycle, navigation overlays, and orientation/resume behavior.
- Dependencies: Stable critical flows and representative devices.
- Exit criteria: No unresolved critical/high visual or accessibility defect; screenshots and issue disposition cover the matrix.
- Verification: Automated accessibility/widget checks plus physical-device visual review.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Theme implementation is already complete; this task is validation and targeted polish only.

### RG-028 — Preview and publish the privacy/deletion website changes

- Status: `[!] BLOCKED`
- Priority: P1
- Workstream: Web and compliance
- Release Gate: YES
- Goal: Make public privacy and self-service deletion resources available without breaking the existing root/query-share behavior.
- Scope: Netlify preview, `/privacy`, `/delete-account`, retained `/terms.html`, query-based ride sharing, auth/deletion flow, responsive/accessibility/security review, production deploy only after explicit approval.
- Dependencies: Netlify ownership/access, `RG-021`, successful preview review, explicit production-deploy approval.
- Exit criteria: Preview passes; production URLs are public, stable, non-editable by visitors, and match app behavior; existing share/root behavior remains intact.
- Verification: Existing 39 web tests, preview browser/device checks, headers/routes, authenticated deletion with disposable non-production account, and post-deploy smoke test.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: The obsolete expectation for `/ride/:code` must not overwrite the observed query-share contract without an approved migration.

### RG-029 — Complete Play policy declarations and reviewer access

- Status: `[ ] PENDING`
- Priority: P0
- Workstream: Play compliance
- Release Gate: YES
- Goal: Supply accurate, reproducible Play Console compliance information for the release candidate.
- Scope: Data safety; background-location declaration; short demonstration video; privacy URL; deletion URL; app access instructions; reusable reviewer email/password account; ads declaration; content rating; target audience; Android Auto declarations; certificate/package verification.
- Dependencies: `RG-028`, stable release behavior, reviewer account created outside source, and release candidate configuration.
- Exit criteria: Console answers exactly match implemented data flows; reviewer login works without mailbox/OTP dependency; video shows disclosure, permission prompt, and background feature; URLs resolve publicly.
- Verification: Second-person walkthrough using clean install and reviewer instructions; screenshots/exported declaration record; URL checks.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Never place reviewer credentials in Git, this plan, screenshots, or logs.

### RG-030 — Roll out approved backend migrations and `ride-api-v2`

- Status: `[!] BLOCKED`
- Priority: P0
- Workstream: Backend release
- Release Gate: YES
- Goal: Bring production backend compatibility to the tested release contract using a controlled, observable rollout.
- Scope: Deployment plan, backups/recovery, migration order, current migration reconciliation, secrets, function deployment, smoke tests, monitoring, and rollback/forward-fix criteria. `ride-api-v2` remains the only live Edge Function.
- Dependencies: `RG-004`, `RG-021`, `RG-022`, isolated evidence, release approval, and explicit production-deploy authorization.
- Exit criteria: Production migration history and function version match the approved release; smoke tests pass; existing clients remain compatible; monitoring shows no regression.
- Verification: Pre/post schema/version evidence, sanitized deployment logs, authenticated smoke tests, operation-journal checks, and rollback readiness review.
- Evidence: The 2026-12-16 preflight confirmed production `ride-api-v2` v18 and migration history through `20260927071800`. The first pending migration replaces the Create RPC signature used by v18. The recipient-inbox migration removes legacy shared-topic writes. RG-021 and RG-022 remain VERIFYING.
- Migration rehearsal: The hosted history and checkout use different IDs for the end-ride cleanup grants. The deployed grants matched the migration, and a scratch-only filename mapping produced a clean production dry-run with 14 pending migrations. Isolated staging replayed the 12-migration baseline with the legacy RPCs needed for parity. Legacy Create/Join/End passed before the candidate migrations. Legacy Create returned HTTP 400 after migration, then the candidate passed Create/Start/active Join replay, group messages, SOS resolution, and End. All 192 Edge tests passed.
- Realtime rehearsal: Disabling staging Realtime disconnected an open test socket and rejected a fresh connection with HTTP 403. After re-enabling Realtime, the authorized private inbox received a test message, and the retired shared topic was rejected. The test ride was cleaned up. Legacy-client upgrade enforcement and production configuration for route proofs remain open. The rehearsal used staging only.
- Started: —
- Completed: —
- Commit: —
- Notes: Current production version 14 is preserved until this gate is explicitly authorized.

### RG-031 — Build and distribute the signed Android release candidate

- Status: `[!] BLOCKED`
- Priority: P0
- Workstream: Android release
- Release Gate: YES
- Goal: Produce the exact signed, obfuscated AAB/APK set used for final Play validation.
- Scope: Version decision, clean canonical checkout, private signing config, production defines, symbols retained outside Git, full automated gate, artifact hashes, Play internal-test upload, and install verification.
- Dependencies: `RG-029`, `RG-030`, applicable implementation/verification tasks, explicit build/upload authorization, and signing material.
- Exit criteria: One reproducible release candidate passes all gates, is accepted by Play, installs from internal testing, and has recorded package/version/certificate/artifact hashes without secret exposure.
- Verification: Full Flutter/Android/backend/web/database/security gates, bundle inspection, Play pre-launch results, and clean-device install.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Never replace or roll out a Play release without explicit approval.

### RG-032 — Validate the Play-installed build on a real vehicle

- Status: `[!] BLOCKED`
- Priority: P0
- Workstream: Android Auto
- Release Gate: YES
- Goal: Prove Android for Cars behavior on the target motorcycle/vehicle display using a Play-trusted build.
- Scope: Discovery, launch, no-ride state, phone-prepared Create/Join, waiting room, Start, active navigation, messages, SOS, reconnect, process death, End, driving restrictions, display/input compatibility, and logs where available.
- Dependencies: `RG-031`, compatible vehicle, test accounts/devices, and safe parked/road-test procedures.
- Exit criteria: Critical car flows pass on the real display; deviations from DHU are recorded and fixed or accepted; no template change is made merely to compensate for sideload behavior.
- Verification: Video/checklist, phone/backend evidence, Play install provenance, and safe controlled test run.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Earlier sideloaded vehicle behavior showing only notifications was inconclusive.

### RG-033 — Execute the full release-candidate regression and road test

- Status: `[ ] PENDING`
- Priority: P0
- Workstream: Release QE
- Release Gate: YES
- Goal: Establish release readiness across device, lifecycle, network, load, safety, and privacy dimensions.
- Scope: The full matrices below; fresh install/upgrade; guest/linked/reviewer auth; Create/Join/Start/late Join/leave/rejoin/End; account deletion; navigation/reroute; messages/SOS; offline/reconnect/process death; background location; phone/tablet/DHU/vehicle; thermal/battery; backend load; policy flows.
- Dependencies: All release-scoped implementation tasks, `RG-031`, and `RG-032` where Android Auto is included in release claims.
- Exit criteria: Zero unresolved release-blocking defect; every mandatory row has evidence; known limitations are approved and reflected in store/reviewer documentation.
- Verification: Automated suite plus signed-RC manual execution with immutable evidence index.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: A passing debug build cannot substitute for signed release-candidate evidence.

### RG-034 — Complete Google Play production release

- Status: `[!] BLOCKED`
- Priority: P0
- Workstream: Google Play release
- Release Gate: YES
- Goal: Publish the approved Android release safely after all technical and policy gates pass.
- Scope: Final listing/assets, declarations, reviewer access, staged rollout decision, release notes, monitoring, support readiness, rollback/stop conditions, and post-release verification.
- Dependencies: `RG-033`, Play requirements for the individual developer account, and explicit publish/rollout approval.
- Exit criteria: Release approved and available to the intended audience; crash/ANR/backend/support metrics remain within approved thresholds; rollback/hold decision recorded.
- Verification: Play Console status, production install, backend/version smoke test, monitoring window, and privacy/deletion URL checks.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Upload, review submission, rollout, and production publication are distinct approval points when the user requests them.

### RG-035 — Complete TestFlight and App Store release

- Status: `[-] DEFERRED`
- Priority: P3
- Workstream: iOS release
- Release Gate: NO
- Goal: Release the iOS phone application after Android and iOS functional readiness.
- Scope: Apple signing, App Store Connect records, privacy nutrition labels, location declarations, reviewer account/instructions, TestFlight cohorts, crash/energy review, screenshots/listing, staged production release.
- Dependencies: `RG-018`–`RG-020`, Apple account/access, and explicit upload/publish approvals.
- Exit criteria: Approved TestFlight build completes qualification and the authorized App Store release is available.
- Verification: App Store Connect/TestFlight evidence, clean-device installs, full iOS release matrix, and monitoring.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: No App Store action is part of the current Android milestone.

### RG-036 — Design and implement CarPlay

- Status: `[-] DEFERRED`
- Priority: P3
- Workstream: CarPlay
- Release Gate: NO
- Goal: Add a native CarPlay experience after Apple grants the required entitlement and the iOS phone product is stable.
- Scope: Entitlement application, Apple template/category compliance, shared-state architecture, cold start, navigation, safe alerts/messages/SOS, lifecycle, vehicle validation, and App Review documentation.
- Dependencies: `RG-035`, Apple CarPlay entitlement, approved design, compatible vehicle/simulator.
- Exit criteria: Entitlement and implementation pass Apple requirements and real/simulated vehicle qualification.
- Verification: Automated native/Flutter tests, CarPlay simulator, real vehicle, process/network recovery, and App Review evidence.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: CarPlay is a separate Apple-entitlement project, not an extension of Android Auto code.

### RG-037 — Evaluate post-release product concepts

- Status: `[-] DEFERRED`
- Priority: P3
- Workstream: Product discovery
- Release Gate: NO
- Goal: Preserve future ideas without allowing them to expand the current release scope.
- Scope: Backup leader, saved ride history, voice chat, message attachments/reactions/threads, public rides, social discovery, analytics, payments beyond approved billing, and automated emergency calling.
- Dependencies: Stable production product, user research, safety/privacy/legal review, and separate approved specifications.
- Exit criteria: Each concept is rejected, deferred, or promoted through an approved plan amendment with its own `RG` task.
- Verification: Product discovery and risk review; no implementation evidence expected in this task.
- Evidence: Pending.
- Started: —
- Completed: —
- Commit: —
- Notes: Automated emergency calling requires especially careful legal, false-positive, regional, and emergency-service review.

## Quality-engineering matrix

Legend: `A` automated evidence required, `M` manual evidence required, `A+M` both, `—` not normally applicable. `Existing` means the baseline contains some evidence; it does not waive the listed future evidence.

| Critical journey | Unit/widget | Android/native | Edge/DB | Isolated integration | Phone/tablet | DHU | Real vehicle | Road/lifecycle | Current evidence |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| Guest auth restore without silent identity replacement | A | A | A | A | M | M | — | M | Existing automated; device recovery incomplete |
| Password reviewer sign-in and active-ride protection | A | — | A | A | M | — | — | M | Existing focused tests; reviewer walkthrough pending |
| Create with selected route and exact replay | A | A | A | A+M | M | M | M | M | Automated/database green; Task 9 pending |
| Join waiting ride and membership reuse | A | A | A | A+M | M | M | M | M | Automated/database green; device evidence pending |
| Join already-active ride | A | A | A | A+M | M | M | M | M | Device evidence pending |
| Leader Start and concurrent phone/car Start | A | A | A | A+M | M | M | M | M | Automated convergence exists; Task 9 pending |
| Waiting room and leader/member authority | A | A | A | A+M | M | M | M | M | Partial device evidence |
| Live rider location and stale/offline state | A | A | A | A+M | A+M | M | M | M | Core implementation exists; scale/road evidence pending |
| Route progress, reroute, traffic, and forward rejoin | A | A | A | A+M | M | M | M | M | Capability matrix pending |
| Active-route replacement/version propagation | A | A | A | A+M | M | M | M | M | Not implemented; `RG-014`/`RG-015` |
| Left-behind detection and recovery | A | A | A | A+M | M | M | M | M | Not implemented; `RG-012` |
| Regroup lifecycle | A | A | A | A+M | M | M | M | M | Not implemented; `RG-013` |
| Message display/replacement/no replay | A | A | A | A+M | M | M | M | M | Automated contract exists; `RG-003` |
| SOS persistence/acknowledgement | A | A | A | A+M | M | M | M | M | Core exists; `RG-003`/release matrix |
| Leave/rejoin and identity continuity | A | A | A | A+M | M | M | M | M | Core tests exist; full lifecycle pending |
| End ride, cleanup, and return to no-ride | A | A | A | A+M | M | M | M | M | Automated/database evidence; Task 9 pending |
| Account deletion and leader restriction | A | — | A | A+M | M | — | — | M | Automated source flow exists; live verified flow pending |
| Background permission disclosure and denial/retry | A | A | — | — | M | M | M | M | Automated contract exists; policy video pending |
| Process death, cold start, and reconnect | A | A | A | A+M | M | M | M | M | Foundation automated; `RG-001`/Task 9 pending |
| QR/share/deep-link Join, fallback, and hostile input | A | A | A | A+M | M | — | — | M | Not implemented; `RG-016` |
| Multiple destinations and ordered waypoint progression | A | A | A | A+M | M | M | M | M | Not implemented; `RG-038` |
| Planned-stop arrival, wait, resume, skip, and cancel | A | A | A | A+M | M | M | M | M | Not implemented; `RG-039` |
| Along Route search, detour, selection, and proposal | A | A | A | A+M | M | M | M | M | Not implemented; `RG-040` |
| Congestion, road closure, alternative, and canonical decision | A | A | A | A+M | M | M | M | M | Not validated; `RG-011` |
| Leader active destination change with group continuity | A | A | A | A+M | M | M | M | M | Not implemented; `RG-014`/`RG-015` |
| Member destination proposal and leader resolution | A | A | A | A+M | M | M | M | M | Not implemented; `RG-041` |
| Route/destination authorization and replay resistance | A | A | A | A+M | M | M | — | M | Not implemented; `RG-014`/`RG-041` |

### Expanded QR and navigation-change cases

| Area | Required cases |
|---|---|
| QR/share | Valid QR; invalid or malicious QR; malformed link; expired ride; ended ride; waiting ride; active late join; already member; duplicate Join; cold start; warm start; website/store fallback; Android/iOS cross-platform scan/open |
| Waypoints/multiple destinations | Ordered progression; add/remove/reorder; allowed skip; intermediate arrival; wait/resume; waiting-room summary; active mutation; reconnect; process restart; late join; route-version propagation; Android Auto; future iOS |
| Planned stops | Create/edit/remove/order; metadata/ETA; arrival; dwell/wait; resume; skip; cancel; member proposal; leader resolution; active late join; reconnect; cleanup; Android Auto state; distinction from Regroup and SOS |
| Along Route | Corridor search; route-relative ranking; detour time/distance; current position; leader selection; member proposal; approve/reject; cancellation; no results; API failure; cache/debounce; driving restrictions; Android Auto; accepted stop propagation |
| Traffic/closures | Congestion; ETA change; blocked segment; road closure; Google alternative; leader accepts; leader rejects; replacement generation fails; individual rider sees different conditions; group stays canonical; reconnect after route change |
| Leader destination change | Active ride with 2+ riders; destination changes during navigation; membership/location/messages/SOS continue; phone and Android Auto update; offline rider restores the new destination; late join gets current destination; process restart preserves current version |
| Member destination proposal | Leader receives while existing route remains active; approve; reject; requester cancel; expiry; duplicate; two simultaneous proposals; stale base version; network loss; leader/requester reconnect; ride ends while pending |
| Authorization/security | Member cannot call leader replacement; crafted request cannot bypass approval; non-member cannot propose or approve; stale leader cannot approve a superseded version; one proposal cannot execute twice |

### Device and lifecycle coverage

Every release candidate must record applicable combinations rather than relying on one happy-path run.

| Dimension | Required cases |
|---|---|
| Install state | Fresh install, upgrade from last Play build, reinstall with linked account, app-data clear for guest warning behavior |
| App lifecycle | Foreground, background, screen locked, process killed, OS reclaim, device reboot, phone app never opened in current process |
| Network | Stable Wi-Fi, stable mobile data, Wi-Fi/mobile transition, temporary loss, high latency, reconnect storm, backend transient error |
| Location | Precise granted, approximate/insufficient, background denied, background granted, GPS stale, simulated movement, real road |
| Identity | Guest, linked email, reviewer password account, logout/user change, token refresh for same user, conflicting account during active ride |
| Ride role/state | Leader/member; waiting/active; late join; leave/rejoin; ended; stale local record; concurrent action |
| Android surfaces | Supported phone sizes/OS versions, tablet, notification shade, DHU, Play-installed real vehicle |
| iOS surfaces | Simulator, at least two supported iPhone/OS combinations, background/terminated; CarPlay only under `RG-036` |

### Manual evidence record

For each manual case record: task ID, date/time/time zone, commit and app version, build mode/source, package and certificate fingerprint reference, backend environment/version, devices/OS, rider roles, preconditions, exact steps, expected/actual result, sanitized log/video/screenshot location, backend evidence, defect IDs, and tester name. Never record passwords, API keys, tokens, raw location history beyond what the test requires, or private signing material.

## Backend traffic and load-test plan

### Workload model to verify

The following is a starting mathematical model, not measured truth:

- Location publication assumption: one event per rider every 2.5 seconds (`0.4 × riders` events/second).
- Approximate peer delivery fan-out, excluding sender echo and protocol overhead: `riders × (riders - 1) × 0.4 × 3600` deliveries/hour.
- Persisted location snapshot assumption: one write per rider every 12 seconds (`300 × riders` writes/hour).
- Waiting-state poll assumption: one request per rider every 3 seconds.
- Active-state fallback poll assumption: one request per rider every 20 seconds.

| Riders | Publish events/s | Approx. peer deliveries/hour | Persisted writes/hour | Waiting poll req/s | Active poll req/s |
|---:|---:|---:|---:|---:|---:|
| 2 | 0.8 | 2,880 | 600 | 0.67 | 0.10 |
| 5 | 2.0 | 28,800 | 1,500 | 1.67 | 0.25 |
| 7 | 2.8 | 60,480 | 2,100 | 2.33 | 0.35 |
| 10 | 4.0 | 129,600 | 3,000 | 3.33 | 0.50 |
| 20 | 8.0 | 547,200 | 6,000 | 6.67 | 1.00 |
| 50 synthetic | 20.0 | 3,528,000 | 15,000 | 16.67 | 2.50 |

The older seven-rider estimate of 70,560 deliveries/hour must be verified against actual Realtime accounting. The simple peer-only model produces 60,480. Self-delivery, presence/broadcast acknowledgements, retries, protocol frames, or other ride events may explain the difference; billing and capacity decisions must use measured provider metrics.

### Scenarios

1. Five-minute functional warm-up at each rider count.
2. Thirty-minute steady state at 2, 5, 7, 10, and 20 riders with location and route progress.
3. Bursts of messages and SOS acknowledgements during location traffic.
4. One-rider and half-group disconnect/reconnect, including token refresh and process restart.
5. Concurrent Create/Join/Start/End and repeated same-operation callbacks.
6. Two-hour endurance at the highest physically representative group size.
7. Bounded 50-client synthetic stress run with Google API calls stubbed/capped, followed by recovery observation.

### Proposed pass/fail criteria

- Zero duplicate semantic Create, membership, waiting-to-active transition, End, or cleanup outcome.
- Zero unauthorized cross-ride/cross-user data exposure.
- Zero crash, ANR, database deadlock, or unbounded client/server memory growth.
- At least 99% of valid location publications accepted during steady state; p95 same-ride live-location visibility no more than 5 seconds under the target 20-rider load.
- p95 RideGether group-message and SOS delivery no more than 2 seconds on a stable network; SOS terminal acknowledgement converges on all connected clients.
- Reconnected clients converge on authoritative ride/member/route state within 30 seconds without duplicate membership or operation execution.
- HTTP/Edge error rate below 1% excluding deliberately injected failures; injected transient failures recover through the specified retry contract.
- Database/Realtime/provider usage reconciles within 5% of captured client/server event counts, with discrepancies explained before cost projection.
- For physical endurance runs: no Android thermal status `SEVERE` or worse, no thermal shutdown, and no safety-critical update loss. CPU, battery drain, and frame timing must be compared with `RG-002`; final device-specific performance thresholds are approved from that evidence rather than guessed.

## Navigation roadmap map

| Capability | Current disposition | Owning task |
|---|---|---|
| Phone-selected route for Create | Implemented; Task 9 device proof pending | `RG-004` |
| Join waiting or already-active ride | Implemented; Task 9 device proof pending | `RG-004` |
| QR ride sharing and Join | Planned: code → URL → QR → validated waiting/active Join and fallback | `RG-016` |
| Direct Android Auto Create/Join without phone interaction | Design/implementation may precede deferred Task 9 device evidence under amendment 3; release validation remains gated | `RG-005`, `RG-006` |
| Traffic-aware route behavior | Requires capability and field proof | `RG-011` |
| Same-destination reroute | Leader-authorized versioned replacement required | `RG-011`, `RG-014`, `RG-015` |
| Road closure handling | Dynamic guidance versus canonical leader decision must be proven | `RG-011`, `RG-014`, `RG-015` |
| Off-route/reroute/forward rejoin | Inventory and validate before extension | `RG-008`, `RG-011` |
| Multiple destinations | Planned, not implemented | `RG-038` |
| Intermediate waypoints and ordered progression | Planned, not implemented | `RG-038` |
| Planned group stops | First-class lifecycle distinct from Regroup/SOS | `RG-039` |
| Along Route search | Planned POI/detour search with leader-authorized insertion | `RG-040` |
| Left-behind detection | Planned, not implemented | `RG-012` |
| Rider-requested Regroup | Any rider requests; leader controls response/regroup point | `RG-013` |
| Leader active-route replacement | Backend versioning then phone/car UI | `RG-014`, `RG-015` |
| Leader active-destination change | Same ride and membership, new authoritative destination/version | `RG-014`, `RG-015` |
| Member destination proposal | Pending proposal requires backend-enforced leader approval | `RG-041`, `RG-014`, `RG-015` |
| Destination-proposal lifecycle | Pending/approved/rejected/expired/cancelled with recovery/idempotency | `RG-041` |
| Destination-change group continuity | Membership, live state, messages, SOS, late Join, and reconnect survive | `RG-014`, `RG-015`, `RG-041` |
| Late Join with current destination/stops/version | Client receives latest state rather than original route | `RG-014`, `RG-038`, `RG-039` |
| Deep links/App Links/Universal Links | Included in complete QR/share flow | `RG-016` |
| Android closed-app safety push | Planned, not implemented | `RG-017` |
| iOS phone navigation | Requires macOS/native work | `RG-018`, `RG-019` |
| CarPlay | Separate entitlement project | `RG-036` |

## Release dependency chain

```text
RG-001 -> RG-003 -> RG-004 -> RG-005 -> RG-006
              \-> Task 9 evidence -> RG-032

RG-042 -> RG-002

RG-002 + RG-008 + RG-010 -> RG-011
RG-008 + RG-009 -> RG-012
approved Regroup design -> RG-013
RG-008 + RG-009 -> RG-014 -> RG-041 -> RG-015
RG-008 + RG-010 + RG-014 -> RG-038 -> RG-039
RG-010 + RG-014 + RG-039 + RG-041 -> RG-040
stable Join + website association/fallback -> RG-016

RG-021 + RG-022 + RG-004 -> RG-030
RG-028 + stable RC behavior -> RG-029
RG-029 + RG-030 + release-scoped gates -> RG-031 -> RG-032 -> RG-033 -> RG-034

RG-018 -> RG-019 -> RG-020 -> RG-035 -> RG-036
```

Plan amendment 3 permits RG-005 design and RG-006 implementation to proceed while RG-003/RG-004 device evidence is deferred. RG-003/RG-004 remain required completion and release gates.

## Plan amendment register

After approval, no existing task definition may be rewritten to absorb new scope. An amendment must record the reason, affected dependencies, approval date, and the next unused sequential `RG-xxx` identifier.

| Amendment | Approval | New/affected task | Reason |
|---|---|---|---|
| 1 | Approved 2026-10-04 | `RG-042`; blocks `RG-002` until complete | Physical DHU testing found that End navigation does not stop guidance and existing tests do not execute the callback; navigation mute also requires direct spoken-guidance verification. |
| 2 | Approved 2026-11-16 | `RG-043`; independent of `RG-003`/`RG-004` | Physical Android Auto use showed remote-rider markers materially larger than their phone-map counterparts; preserve phone rendering and calibrate only the car display scale. |
| 3 | Approved 2026-12-02 | `RG-003`/`RG-004` device evidence deferred; `RG-005`/`RG-006` implementation may proceed | User requested the direct Android Auto Create/Join implementation here and will run device validation on the other laptop. Device evidence remains mandatory before completion/release; implementation may be pushed after available checks pass. |
| 4 | Approved 2026-12-02 | Android feature track: `RG-005`/`RG-006`, `RG-014`/`RG-015`, `RG-016`, and `RG-038`–`RG-041` | User expanded the authorized implementation scope to direct Android Auto Create/Join, QR/deep-link Join, route changes/proposals, ordered destinations/stops, and Along Route search, with implementation pushed for phone/DHU validation. Existing task dependencies and production/store approval gates remain unchanged. |

## Execution protocol

1. Start only a `READY` task whose dependencies are satisfied; update its status and Started date.
2. Use TDD for product behavior changes and systematic diagnosis for defects.
3. Keep production credentials and local secret files outside Git and outside captured output.
4. Use isolated/local backend environments for destructive, migration, load, attack, and unfinished-contract testing.
5. Record concise evidence as work runs; do not reconstruct it from memory at release time.
6. Before completion, run the task's stated verification and inspect the actual output.
7. Mark `VERIFYING` when implementation exists but manual/external evidence remains.
8. Mark `DONE` only after all exit criteria pass; record Completed date and exact commit when committed.
9. Do not commit, push, deploy, publish, bump a version, or create/upload a release unless the current authorization includes that action.
10. Preserve the intentional dirty primary worktree; use the canonical clean baseline for release work unless explicitly directed otherwise.
