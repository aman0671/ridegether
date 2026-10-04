# Android Auto Prepared Create/Join Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an explicit phone-prepared, Android-Auto-confirmed Create/Join flow with durable recovery, a canonical car screen stack, Create-to-waiting-room behavior, and a separate idempotent leader Start Ride action.

**Architecture:** One Dart-owned `CarPreparedOperationController` persists the validated draft, handoff, and unresolved execution and projects only safe state through the existing shared runtime. `ride-api-v2` adds route preview plus durable Create/Join/Start operation recovery. Android Auto uses one `PaneTemplate` root for every non-active state and pushes the existing `NavigationTemplate` screen only for an authoritative active ride.

**Tech Stack:** Flutter/Dart, Supabase Auth/PostgreSQL/Edge Functions (Deno), Android/Kotlin, Android for Cars App Library 1.7.0, SharedPreferences, Flutter MethodChannel, pgTAP.

**Spec:** `docs/superpowers/specs/2026-09-29-android-auto-create-join-template-proposal.md`

## Global Constraints

- Phone prepares and validates; Android Auto only confirms or cancels.
- Car Ready begins only after **Continue on Android Auto** and expires exactly 15 minutes later.
- Create, Join, and Start use stable operation UUIDs; Retryable Failure always resolves/retries the same UUID.
- Create produces a waiting ride with the phone-selected route; Start Ride remains separate and leader-only.
- Join waiting ride enters Waiting Room; Join active ride enters the existing active-navigation screen.
- One prepared car handoff exists at a time; handoff cancellation/expiry does not delete a valid phone draft.
- Same-user token refresh preserves the handoff; logout, user change, authorization loss, or invalid security context invalidates it.
- Full payload and auth state remain in Dart-owned app-private persistence; Kotlin receives only safe summaries and opaque identifiers.
- Android Auto never requests permissions, presents the background-location disclosure, opens a browser, or invokes Activity-only UI.
- Keep `ride-api-v2` as the only Edge Function and the existing `NavigationTemplate` for active rides.
- Do not change Android Auto templates until Tasks 1-7 and the isolated database gate pass.
- Do not commit, push, deploy, bump versions, build/upload a release, or touch production Supabase without later explicit authorization.
- Database migrations require isolated/local full-sequence reset and pgTAP before any deployment proposal.

## Review Focus

- A request reaches the server just before process death: recovery finds the existing result before any resend and retains the same UUID (Tasks 2, 4).
- The Supabase token refreshes while the user UUID stays the same: the handoff remains Car Ready and executable (Tasks 4, 5).
- A handoff expires while the confirmation pane is visible: the click-time check rejects it without mutation (Tasks 4, 8).
- Waiting/active state arrives while confirmation or recovery content is visible: the stack becomes canonical and Back exposes no stale action (Task 8).
- A phone edit races a car confirmation: draft revision and serialized mutation checks allow only one authoritative outcome (Tasks 4, 6, 7).

---

### Task 1: Prepared-operation domain and durable store

**Files:**
- Create: `ridegether_v2/lib/features/android_auto/domain/car_prepared_operation.dart`
- Create: `ridegether_v2/lib/features/android_auto/data/car_prepared_operation_store.dart`
- Create: `ridegether_v2/test/android_auto/car_prepared_operation_store_test.dart`
- Modify: `ridegether_v2/lib/features/android_auto/data/car_pending_operation_store.dart`

**Interfaces:**
- Produces: `CarPreparedOperationRecord`, `ValidatedRideDraft`, `CarHandoff`, `CarExecutionState`, and `CarPreparedOperationStore.read/write/clear`.
- Persistence schema: one versioned record containing draft, optional handoff, optional execution, safe summary, user UUID, timestamps, request hash, and known result IDs; no credentials.
- Migration: production reads any existing pending-operation record and converts it to unresolved execution or safely ignores malformed data, then removes the legacy key.

- [ ] **Step 1: Write failing serialization and security tests**

Cover Create/Join round trips, UTC `readyAt`/`expiresAt`, route payload recovery, unresolved execution UUID recovery, malformed-version rejection, and recursive absence of token/password/authorization/session fields.

- [ ] **Step 2: Write failing legacy-store migration tests**

Assert a current pending Create record preserves operation UUID/hash/result IDs and malformed legacy JSON does not erase a separate valid draft.

- [ ] **Step 3: Run RED**

```powershell
Set-Location C:\RideGether_V2_Planning_Pack\.worktrees\live-rider-markers\ridegether_v2
flutter test test/android_auto/car_prepared_operation_store_test.dart
```

Expected: FAIL because the prepared-operation domain/store do not exist.

- [ ] **Step 4: Implement immutable domain types and store**

Use injected `DateTime Function()` only in controllers, encode timestamps as UTC ISO-8601, use a dedicated SharedPreferences key such as `android_auto.prepared_operation.v1`, and never expose the full persisted map through a debug/channel method.

- [ ] **Step 5: Run GREEN**

Run the Task 1 command; expected: all tests pass.

---

### Task 2: Backend route preview and durable Create/Join/Start operations

**Files:**
- Create: `ridegether_v2/supabase/migrations/20260930000000_car_prepared_operations.sql`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/handler.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts`
- Modify: `ridegether_v2/supabase/tests/car_operation_idempotency.sql`

**Interfaces:**
- Produces Edge actions `route_preview` and `operation_state`.
- Extends optional `operationId` semantics for `join` and `start`; normal phone calls without an operation ID preserve existing behavior.
- Extends Create input with optional selected route; when present, the database transaction creates ride/member/access/active-route together.
- Generalizes `private.ride_client_operations.operation_type` to `create`, `join`, and `start` without removing 30-day retention, user isolation, account cleanup, or ride-deletion independence.

- [ ] **Step 1: Add failing Deno route-preview tests**

Assert authenticated origin/destination/travel-mode validation returns candidates without inserting a ride, and malformed coordinates/mode fail with stable codes.

- [ ] **Step 2: Add failing Deno operation tests**

For Create, Join, and Start, assert exact replay, hash conflict, user isolation, pending/terminal recovery, and returned waiting/active state. Assert first execution validates route/code/leader/ride state while replay resolves the journal before repeating those checks.

- [ ] **Step 3: Add failing pgTAP coverage**

Assert full-sequence migration, atomic Create-with-route, operation type constraint, exact/conflicting replay, ride-deletion survival, retention, and account cleanup.

- [ ] **Step 4: Run focused RED**

```powershell
Set-Location C:\RideGether_V2_Planning_Pack\.worktrees\live-rider-markers\ridegether_v2
deno test --allow-env --allow-read --filter "route preview|operation replay|operation recovery|start replay|join replay" supabase/functions/ride-api-v2/ride_api_contract_test.ts
```

Expected: FAIL for missing actions/generalized journal behavior.

- [ ] **Step 5: Implement minimal Edge and SQL contracts**

Keep Google route computation in `ride-api-v2`. Include selected route in the Create request hash. Make Start exact replay return the already-active ride, and Join exact replay return the original membership/ride state. Preserve `create_operation_state` as a compatibility wrapper while new code uses typed `operation_state`.

- [ ] **Step 6: Run focused GREEN and static checks**

```powershell
deno fmt --check supabase/functions/ride-api-v2
deno lint supabase/functions/ride-api-v2
deno test --allow-env --allow-read --filter "route preview|operation replay|operation recovery|start replay|join replay" supabase/functions/ride-api-v2/ride_api_contract_test.ts
```

Expected: all pass. Do not touch a remote Supabase project.

- [ ] **Step 7: Run the isolated database gate in visible PowerShell**

Use the established local project-scoped Supabase CLI/Docker procedure: start an isolated local stack, run a clean `db reset --local --no-seed`, execute all pgTAP files, lint the database, and stop the stack. Run it in visible PowerShell and report the result. Stop for user intervention only if the environment genuinely prevents execution.

Expected: the full migration sequence applies and every pgTAP assertion passes.

---

### Task 3: Dart Ride API and authoritative ride-session integration

**Files:**
- Modify: `ridegether_v2/lib/features/rides/data/ride_api.dart`
- Modify: `ridegether_v2/lib/features/rides/application/ride_session_controller.dart`
- Modify: `ridegether_v2/test/rides/ride_api_test.dart`
- Modify: `ridegether_v2/test/rides/ride_session_controller_test.dart`

**Interfaces:**
- Produces: `RideApi.previewRouteOptions(...)`, `RideApi.recoverOperation(operationId, type)`, optional selected-route support on `createRide`, optional operation UUID on `startRide`, and authoritative Join/Start results.
- Produces: `RideSessionController.createRide(..., selectedRoute:)`, `join(..., operationId:)`, and `startRide({operationId})` while preserving existing phone calls.

- [ ] **Step 1: Write failing API request/response tests**

Pin exact action names, typed recovery, selected-route serialization, and optional Join/Start operation IDs. Assert API errors expose stable codes without raw response details.

- [ ] **Step 2: Write failing controller-state tests**

Assert Create with route ends in `waitingRoom` with `activeRoute`, Join waiting/active maps correctly, and Start with an operation UUID becomes active only from a definitive result.

- [ ] **Step 3: Write the failing phone/car concurrent Start test**

Run the existing phone Start path without an operation UUID concurrently with Android Auto Start using its stable UUID. Assert the backend performs exactly one waiting-to-active transition, emits no duplicated transition side effects, and both callers converge on the same authoritative Active Ride. Retrying the car request must reuse the same Start UUID.

- [ ] **Step 4: Run RED**

```powershell
flutter test test/rides/ride_api_test.dart test/rides/ride_session_controller_test.dart
```

- [ ] **Step 5: Implement the minimal API/controller extensions**

Do not change existing direct phone behavior when optional car parameters are absent.

- [ ] **Step 6: Run GREEN**

Run the Task 3 command; expected: all tests pass.

---

### Task 4: Prepared-operation controller, expiry, invalidation, and recovery

**Files:**
- Create: `ridegether_v2/lib/features/android_auto/application/car_prepared_operation_controller.dart`
- Create: `ridegether_v2/test/android_auto/car_prepared_operation_controller_test.dart`
- Modify: `ridegether_v2/lib/features/android_auto/application/car_ride_coordinator.dart`
- Modify: `ridegether_v2/test/android_auto/car_ride_coordinator_test.dart`

**Interfaces:**
- Produces: `validateCreateDraft`, `validateJoinDraft`, `markDraftEdited`, `handoffToCar`, `cancelHandoff`, `confirmPreparedOperation`, `resolveOperation`, `startRide`, `restore`, and `handleAuthContext`.
- Consumes Task 1 store and Task 3 API/session methods.
- `confirmPreparedOperation` accepts only handoff UUID, draft revision, and native execution UUID; it loads the full payload from Dart persistence.

- [ ] **Step 1: Write failing draft/handoff tests**

Cover Draft -> Validated -> Car Ready, exact 15-minute expiry, new handoff UUID/fresh expiry after cancel or expiry, retained valid draft, edit requiring revalidation, and one-handoff supersession.

- [ ] **Step 2: Write failing invalidation/auth tests**

Cover logout, different user, authorization loss, relevant ride change, route/code invalidation, and phone/car cancellation. Assert same-user token refresh leaves Car Ready unchanged.

- [ ] **Step 3: Write failing race/recovery tests**

Cover click-time expiry, phone edit racing confirmation, process death in Car Ready/executing, transient auth restore retaining state, no anonymous replacement, and `RetryableFailure -> Executing` with the identical UUID for Create/Join/Start. Persisted Start recovery must retain `operationType = start` and must never dispatch through Create or Join recovery.

- [ ] **Step 4: Run RED**

```powershell
flutter test test/android_auto/car_prepared_operation_controller_test.dart test/android_auto/car_ride_coordinator_test.dart
```

- [ ] **Step 5: Implement the serialized state machine**

Persist before any possible server dispatch. On recovery, call `operation_state` first. Permit a resend only when the server definitively reports no committed result and the same UUID/request hash remains valid. Publish terminal ride state before clearing execution persistence.

- [ ] **Step 6: Run GREEN**

Run the Task 4 command; expected: all tests pass.

---

### Task 5: Runtime ownership, authentication semantics, and channel v2

**Files:**
- Modify: `ridegether_v2/lib/core/runtime/ridegether_runtime.dart`
- Modify: `ridegether_v2/lib/core/navigation/app_router.dart`
- Modify: `ridegether_v2/lib/features/android_auto/domain/car_runtime_contract.dart`
- Modify: `ridegether_v2/lib/features/android_auto/infrastructure/android_car_runtime_channel.dart`
- Modify: `ridegether_v2/test/core/runtime/ridegether_runtime_test.dart`
- Modify: `ridegether_v2/test/android_auto/car_runtime_contract_test.dart`
- Modify: `ridegether_v2/test/android_auto/android_car_runtime_channel_test.dart`

**Interfaces:**
- Runtime owns one shared prepared-operation controller/store and injects it into phone routes and `CarRideCoordinator`.
- Protocol v2 commands: `confirmPreparedOperation`, `cancelPreparedOperation`, `resolveOperation`, and `startRide`.
- Snapshot v2 adds safe `preparedOperation`; direct native Create/Join/select-route payload commands are rejected.

- [ ] **Step 1: Write failing ownership/bootstrap tests**

Assert phone and car share the exact controller, auth restores before prepared-state restore, same-user refresh does not invalidate, and transient auth failure retains durable state without anonymous sign-in.

- [ ] **Step 2: Write failing protocol/security tests**

Assert stale revision/handoff rejection, supported commands, safe summary fields, and recursive rejection/absence of credentials, coordinates, encoded polylines, route tokens, display names, and join codes from native execution payloads.

- [ ] **Step 3: Run RED**

```powershell
flutter test test/core/runtime/ridegether_runtime_test.dart test/android_auto/car_runtime_contract_test.dart test/android_auto/android_car_runtime_channel_test.dart
```

- [ ] **Step 4: Implement runtime wiring and protocol v2**

Compare authenticated user UUID/security validity rather than token text. Keep the single application engine/runtime and single `RideSessionController` unchanged.

- [ ] **Step 5: Run GREEN**

Run the Task 5 command; expected: all tests pass.

**Foundation gate:** Tasks 1-7 and the isolated database gate must pass before adding Android Auto template code.

---

### Task 6: Phone Create preparation and explicit handoff

**Files:**
- Create: `ridegether_v2/lib/features/rides/presentation/car_create_route_screen.dart`
- Create: `ridegether_v2/lib/features/rides/presentation/route_candidate_picker.dart`
- Modify: `ridegether_v2/lib/features/rides/presentation/create_ride_screen.dart`
- Modify: `ridegether_v2/lib/features/rides/presentation/route_choice_screen.dart`
- Modify: `ridegether_v2/lib/core/navigation/app_router.dart`
- Modify: `ridegether_v2/test/rides/live_ui_test.dart`
- Modify: `ridegether_v2/test/rides/ride_flow_widget_test.dart`

**Interfaces:**
- Existing **Create Ride** phone behavior remains available.
- New phone path validates origin/destination/travel mode, previews/selects a route without creating a ride, then calls `handoffToCar` only from **Continue on Android Auto**.
- `RouteCandidatePicker` contains reusable route-choice presentation; it owns no ride/session mutation.

- [ ] **Step 1: Write failing phone-flow tests**

Assert no handoff before explicit action, selected route summary, no ride creation during validation/handoff, edit invalidation, disabled handoff after edits, and successful revalidation/re-handoff with a new UUID.

- [ ] **Step 2: Run RED**

```powershell
flutter test test/rides/live_ui_test.dart test/rides/ride_flow_widget_test.dart --plain-name "Android Auto Create preparation"
```

- [ ] **Step 3: Extract the route picker and add the preparation route**

Keep the existing ride-bound route-choice behavior intact. Do not place complete draft data in GoRouter query parameters; use the shared Dart controller.

- [ ] **Step 4: Run GREEN plus existing route-choice tests**

```powershell
flutter test test/rides/live_ui_test.dart test/rides/ride_flow_widget_test.dart
```

Expected: all existing and new phone UI tests pass.

---

### Task 7: Phone Join validation and explicit handoff

**Files:**
- Modify: `ridegether_v2/lib/features/rides/presentation/join_ride_screen.dart`
- Modify: `ridegether_v2/test/rides/live_ui_test.dart`
- Modify: `ridegether_v2/test/rides/late_join_routing_test.dart`

**Interfaces:**
- Existing direct **Join** remains available.
- The car path previews the normalized code, displays waiting/active summary, and exposes **Continue on Android Auto** only after validation.

- [ ] **Step 1: Write failing Join preparation tests**

Assert invalid/ended ride rejection, waiting/active preview labels, no membership creation during validation, explicit handoff, code edit invalidation, and re-handoff with a new UUID.

- [ ] **Step 2: Run RED**

```powershell
flutter test test/rides/live_ui_test.dart test/rides/late_join_routing_test.dart --plain-name "Android Auto Join preparation"
```

- [ ] **Step 3: Implement minimal Join preparation UI**

Keep text entry and detailed errors on the phone. Do not add car-side code input.

- [ ] **Step 4: Run GREEN**

```powershell
flutter test test/rides/live_ui_test.dart test/rides/late_join_routing_test.dart
```

Expected: all pass.

---

### Task 8: Native safe model, canonical flow screen, and stack router

**Files:**
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarFlowScreen.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarScreenRouter.kt`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarFlowScreenTest.kt`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarScreenRouterTest.kt`
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/CarRuntimeBridge.kt`
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarSession.kt`
- Modify: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/CarRuntimeBridgeTest.kt`
- Modify: `ridegether_v2/android/app/build.gradle.kts`

**Interfaces:**
- `NativeCarRuntimeSnapshot` parses protocol v2 into a typed safe prepared-operation summary.
- `RideGetherCarFlowScreen` always returns `PaneTemplate` and refreshes content in place.
- `RideGetherCarScreenRouter.reconcile(snapshot)` enforces `[flow]` or `[flow, navigation]` and never stacks transient states.
- Add `testImplementation("androidx.car.app:app-testing:1.7.0")` only if needed to inspect actual templates/stacks; do not upgrade runtime dependencies.

- [ ] **Step 1: Write failing safe-model/action tests**

Assert summary parsing, malformed/sensitive projection rejection, one UUID on first Create/Join/Start click, and identical UUID on resolve/retry callbacks.

- [ ] **Step 2: Write failing template tests**

Assert the root is always `PaneTemplate`; verify copy/actions for restoring, no handoff, Create, Join, executing, Retryable Failure, expired/invalid, phone setup, leader waiting, and rider waiting.

- [ ] **Step 3: Write failing stack tests**

Assert transient refreshes stay depth one; authoritative Waiting Room removes obsolete screens; Active Ride yields exactly flow+existing navigation; duplicate active snapshots do not push again; Back never reveals an actionable stale confirmation.

- [ ] **Step 4: Run scoped Android RED in visible PowerShell**

```powershell
Set-Location C:\RideGether_V2_Planning_Pack\.worktrees\live-rider-markers\ridegether_v2
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "*CarRuntimeBridgeTest" --tests "*RideGetherCarFlowScreenTest" --tests "*RideGetherCarScreenRouterTest"
```

Run the command in visible PowerShell and report the result; stop for user intervention only if the environment genuinely prevents execution. Expected initial failure: missing classes/protocol.

- [ ] **Step 5: Implement the root pane and canonical router**

Dispatch all Screen/ScreenManager work on the car main thread. Disable mutation actions while executing. On Retry, reconstruct the action with the execution UUID from the snapshot; never call `CarRuntimeAction.create` again.

- [ ] **Step 6: Run scoped Android GREEN in visible PowerShell**

Run the Task 8 command; expected: all tests pass.

---

### Task 9: Navigation configuration and cold-start regression gate

**Files:**
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/AndroidAutoNavigationManifestContractTest.kt`
- Modify: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarRuntimeRecoveryTest.kt`
- Modify: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarAppServiceTest.kt`
- Modify only if a test exposes a defect: `ridegether_v2/android/app/src/main/AndroidManifest.xml`, `ridegether_v2/android/app/src/main/res/xml/automotive_app_desc.xml`

**Interfaces:**
- Produces source/test evidence for NAVIGATION category, `NAVIGATION_TEMPLATES`, `ACCESS_SURFACE`, templated descriptor, exported service, and existing `NavigationTemplate`.

- [ ] **Step 1: Add manifest/template contract tests**

Assert the exact declarations documented by the spec and that active routing still constructs `RideGetherNavigationScreen`/`NavigationTemplate`.

- [ ] **Step 2: Extend car-only process-death tests**

Restore Car Ready and unresolved execution with no Activity, UI prompt, browser, permission request, disclosure, duplicate engine, or duplicate bridge registration.

- [ ] **Step 3: Run scoped Android tests in visible PowerShell**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "*AndroidAutoNavigationManifestContractTest" --tests "*RideGetherCarRuntimeRecoveryTest" --tests "*RideGetherCarAppServiceTest" --tests "*RideGetherFlutterEngineOwnerTest"
```

Expected: all pass.

---

### Task 10: Full verification and implementation stop

**Files:**
- Modify only tests/docs if verification exposes a defect.
- Update: `.superpowers/sdd/2026-09-29-android-auto-shared-runtime/progress.md`

**Interfaces:**
- Produces a GO/NO-GO report for manual DHU/Play-installed vehicle testing. It does not create a release.

- [ ] **Step 1: Run focused/full Flutter verification in visible PowerShell**

```powershell
Set-Location C:\RideGether_V2_Planning_Pack\.worktrees\live-rider-markers\ridegether_v2
flutter test test/android_auto test/core/runtime test/rides/ride_api_test.dart test/rides/ride_session_controller_test.dart test/rides/live_ui_test.dart test/rides/late_join_routing_test.dart test/rides/ride_flow_widget_test.dart
flutter analyze
```

Expected: all tests pass and analyze reports no issues.

- [ ] **Step 2: Run full Android app tests in visible PowerShell**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest
```

Expected: all app unit tests pass.

- [ ] **Step 3: Run backend/static verification in visible PowerShell**

```powershell
deno fmt --check supabase/functions/ride-api-v2
deno lint supabase/functions/ride-api-v2
deno test --allow-env --allow-read supabase/functions/ride-api-v2
git diff --check
```

Expected: all pass.

- [ ] **Step 4: Repeat isolated database reset/pgTAP gate**

Apply the entire migration sequence to a clean local/isolated database, run all pgTAP suites, and lint. Never substitute production for this gate.

- [ ] **Step 5: Run the established redacted security scan**

Scan non-ignored working tree, staged projection, and reachable history without printing raw findings or secret values. Classify only rule/file/line metadata.

- [ ] **Step 6: Update the ledger and stop**

Record exact test counts, database evidence, stack behavior, security result, and remaining DHU/real-vehicle manual checks. Do not commit, push, deploy, bump a version, build/upload an AAB, or modify production Supabase.
