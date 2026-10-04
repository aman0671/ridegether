# Android Auto Shared Runtime Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build one application-owned Flutter/Dart runtime that restores authentication and authoritative ride state for both the phone and Android Auto before any car Create/Join templates are added.

**Architecture:** `RideGetherApplication` lazily creates and caches exactly one Flutter engine. Its Dart entrypoint constructs one `RideGetherRuntime`; the phone router and a new `CarRideCoordinator` share the same `RideSessionController`, while versioned method channels expose safe snapshots and commands without exposing authentication material.

**Tech Stack:** Flutter/Dart, Android Kotlin/Flutter embedding, Android for Cars App Library, Supabase Auth/Edge Functions/Postgres, Flutter MethodChannel, JUnit, Flutter Test, Deno tests, pgTAP.

**Spec:** `docs/superpowers/specs/2026-09-29-android-auto-shared-runtime-design.md`

## Global Constraints

- Exactly one application-owned `FlutterEngine` and Dart runtime may exist per Android process.
- `MainActivity` and Android Auto must use the same engine/runtime.
- Supabase Auth, `RideApi`, `RideSessionController`, and authoritative ride state remain in Dart.
- Do not copy authentication tokens, sessions, credentials, or secrets into Kotlin, custom SharedPreferences, templates, logs, or channel payloads.
- Android Auto cold start must work without a prior `MainActivity` instance.
- Restore auth before validating stored ride/member identity and restoring `RideSessionController`.
- For Android Auto, generate one operation UUID in the native logical-action owner, reuse it for host retries, and have Dart validate/forward it unchanged. Non-car Dart callers may use the shared Dart generator.
- Store durable Create replay protection in an independent operation table that survives ride deletion.
- Never bypass location permission or the prominent background-location disclosure.
- Do not add Create/Join Android Auto templates in this plan.
- Keep `ride-api-v2` as the only Edge Function; do not deploy it or any migration.
- Preserve the dirty worktree; do not reset, clean, stash, restore, or discard unrelated work.
- Do not bump the version, build/upload a release, commit, push, merge, or deploy during plan review.

## Review Focus

- **Car service and phone start concurrently:** both receive the same engine and Dart entrypoint executes once; Task 7 tests this.
- **Create succeeds but its response is lost before process death:** restart resolves the same operation without creating another ride; Tasks 3 and 4 test this.
- **Auth identity changes while a command is pending:** stale completion cannot mutate/publish the new identity's state; Task 4 tests generation invalidation.
- **Stored Supabase session restoration fails transiently:** bootstrap exposes a retryable auth error and never silently creates a replacement anonymous identity; Task 2 tests this.
- **Permission/disclosure is incomplete:** car returns `phone_setup_required` and never invokes a permission/disclosure request; Task 5 tests this.
- **A channel snapshot or error accidentally includes sensitive auth fields/raw exceptions:** contract serialization rejects/omits them; Tasks 1 and 6 test the complete payload.
- **Headless car-only startup accidentally enters an Activity-only path:** no browser, UI, permission, or disclosure operation runs; Task 9 tests this.

---

### Task 1: Versioned car runtime contract

**Files:**
- Create: `ridegether_v2/lib/features/android_auto/domain/car_runtime_contract.dart`
- Create: `ridegether_v2/test/android_auto/car_runtime_contract_test.dart`

**Interfaces:**
- Produces: `CarRuntimeCommand.fromChannel(Object?)`, `CarRuntimeSnapshot.toChannel()`, `CarRuntimeResponse.toChannel()`, `CarRuntimeStatus`, `CarAuthStatus`, `CarRideStatus`, `CarOperationState`, and `CarPhoneSetupState` using protocol version `1`.

- [ ] **Step 1: Write failing serialization/validation tests**

Test exact round trips for the approved snapshot fields. Test missing/unsupported protocol, malformed UUID operation ID, unsupported command, and mismatched payload types. Assert that the decoded command preserves the native UUID unchanged through response serialization. Recursively inspect serialized maps and assert that keys matching `token`, `authorization`, `session`, `password`, `secret`, or `credential` never occur.

- [ ] **Step 2: Run the contract test and verify RED**

```powershell
flutter test test/android_auto/car_runtime_contract_test.dart
```

Expected: FAIL because the contract types do not exist.

- [ ] **Step 3: Implement the immutable contract types**

Use `CarRuntimeCommand.fromChannel(Object?)` for strict decoding and safe `invalid_payload`, `unsupported_protocol`, and `unsupported_command` failures. `CarRuntimeSnapshot.toChannel()` must emit only the fields listed in the spec and the exact phone message `Complete setup on phone`.

- [ ] **Step 4: Run GREEN and format only the two files**

```powershell
dart format lib/features/android_auto/domain/car_runtime_contract.dart test/android_auto/car_runtime_contract_test.dart
flutter test test/android_auto/car_runtime_contract_test.dart
```

Expected: PASS.

---

### Task 2: Extract one Dart runtime container

**Files:**
- Create: `ridegether_v2/lib/core/runtime/ridegether_runtime.dart`
- Create: `ridegether_v2/test/core/runtime/ridegether_runtime_test.dart`
- Modify: `ridegether_v2/lib/main.dart`
- Modify: `ridegether_v2/lib/core/navigation/app_router.dart`
- Modify: `ridegether_v2/lib/features/rides/application/ride_session_controller.dart`
- Test: `ridegether_v2/test/auth/auth_bootstrap_test.dart`
- Test: `ridegether_v2/test/rides/ride_session_controller_test.dart`

**Interfaces:**
- Produces: `RideGetherRuntime.bootstrap(RideGetherRuntimeDependencies) -> Future<RideGetherRuntime>`, `RideSessionController.resetForAuthChange()`, and one exposed `AppRouter appRouter`, `RideApi rideApi`, `AuthBootstrap authBootstrap`, and `RideSessionController sessionController` where `identical(sessionController, appRouter.sessionController)` is true.

- [ ] **Step 1: Write failing ownership/order tests**

Test that concurrent `bootstrap` calls share one Future/result; auth restoration precedes recovery; one controller is supplied to both consumers; a transient recovery failure preserves the scoped identity; and terminal recovery clears it. Add a distinct transient session-restore failure fixture and assert `signInAnonymously` is never called and bootstrap remains retryable. Use fakes only—no live Supabase or platform channel.

- [ ] **Step 2: Run RED**

```powershell
flutter test test/core/runtime/ridegether_runtime_test.dart
```

Expected: FAIL because `RideGetherRuntime` is absent.

- [ ] **Step 3: Extract current `main.dart` construction into `RideGetherRuntime.bootstrap`**

Keep production dependency defaults equivalent to current `main.dart`. Change `AppRouter` to accept the runtime-owned `RideSessionController` instead of constructing/replacing an independent instance. Replace controller reassignment during sign-out with `resetForAuthChange()`, which invalidates pending operations and resets the same instance. Preserve account/auth listeners and current navigation routes.

- [ ] **Step 4: Make `main()` bootstrap then run the existing app**

`main()` must remain the only Dart entrypoint and call `runApp` once using `runtime.appRouter.router`. Do not create a background entrypoint or second isolate.

- [ ] **Step 5: Run focused regression checks**

```powershell
flutter test test/core/runtime/ridegether_runtime_test.dart test/auth/auth_bootstrap_test.dart test/rides/ride_session_controller_test.dart
flutter analyze
```

Expected: all pass; analyze reports no issues.

---

### Task 3: Backend-safe Create operation IDs

**Files:**
- Create: `ridegether_v2/supabase/migrations/20260929000000_car_operation_idempotency.sql`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/handler.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts`
- Modify: `ridegether_v2/lib/features/rides/data/ride_api.dart`
- Modify: `ridegether_v2/lib/features/rides/application/ride_session_controller.dart`
- Modify: `ridegether_v2/test/rides/ride_api_test.dart`
- Modify: `ridegether_v2/test/rides/ride_session_controller_test.dart`

**Interfaces:**
- Produces: `RideApi.createRide({required String operationId, ...})`, `RideApi.recoverCreateOperation(String operationId)`, and optional operation-ID forwarding in `RideSessionController.createRide`/`join`; `ride-api-v2` actions `create` and `create_operation_state` validate UUID operation IDs; independent `ride_client_operations` rows survive ride deletion.

- [ ] **Step 1: Add failing Deno contract tests**

Assert: missing/invalid operation ID is rejected; exact Create replay for the same authenticated user and request hash returns the original ride/member without a second create call; same ID with different input returns `operation_id_conflict`; another user cannot recover the operation; absent recovery returns `operation_not_found`; and replay metadata remains after the ride record is deleted. Keep Join's existing single-membership/reactivation tests green.

- [ ] **Step 2: Add failing Flutter request tests**

Assert `create` includes the UUID in its signed/canonical body, `create_operation_state` sends only the operation ID, and controller retries forward the original ID.

- [ ] **Step 3: Run RED**

```powershell
deno test --allow-env --allow-read --filter "operation id|create replay|create operation" supabase/functions/ride-api-v2/ride_api_contract_test.ts
flutter test test/rides/ride_api_test.dart test/rides/ride_session_controller_test.dart
```

Expected: FAIL for the new operation contract.

- [ ] **Step 4: Implement the migration contract**

Create a narrowly scoped `ride_client_operations` table keyed by `(user_id, operation_id)` with type, request hash, status, result identifiers, and timestamps. It must not cascade from rides, and account deletion/retention cleanup must remove its user-linked rows explicitly. Update the transactional create helper so exact replay returns the original ride/leader member while it exists, operation status remains terminal after ride deletion, and hash mismatch fails. Existing ride rows remain unchanged.

- [ ] **Step 5: Implement handler and Dart API support**

Validate operation IDs, include them in integrity canonicalization, map duplicate races to the original result, expose creator-scoped recovery, and keep `ride-api-v2` as the only function. Join continues to use existing membership idempotency while carrying the coordinator operation ID for correlation.

- [ ] **Step 6: Run focused backend/Flutter GREEN**

```powershell
deno fmt --check supabase/functions/ride-api-v2
deno lint supabase/functions/ride-api-v2
deno test --allow-env --allow-read --filter "operation id|create replay|create operation|join" supabase/functions/ride-api-v2/ride_api_contract_test.ts
flutter test test/rides/ride_api_test.dart test/rides/ride_session_controller_test.dart
```

Expected: all pass. Database reset/pgTAP remains a visible long-command gate when Docker is available.

---

### Task 4: Car coordinator and process-safe operation recovery

**Files:**
- Create: `ridegether_v2/lib/features/android_auto/application/car_ride_coordinator.dart`
- Create: `ridegether_v2/lib/features/android_auto/data/car_pending_operation_store.dart`
- Create: `ridegether_v2/test/android_auto/car_ride_coordinator_test.dart`
- Modify: `ridegether_v2/lib/core/runtime/ridegether_runtime.dart`

**Interfaces:**
- Consumes: Task 1 contract, Task 2 shared controller, Task 3 operation-aware API.
- Produces: `CarRideCoordinator.initialize()`, `snapshot`, `snapshots`, `execute(CarRuntimeCommand)`, and `CarPendingOperationStore` containing only operation ID/type/hash and known ride/member IDs. Android Auto operation IDs originate in Kotlin and are preserved unchanged by Dart.

- [ ] **Step 1: Write failing coordinator state tests**

Cover starting→restoring→ready, shared-controller identity, monotonic revisions, unchanged forwarding of a native-owned UUID, one execution for repeated identical operation IDs, conflict for reused ID/different hash, serial Create/Join mutations, safe error mapping, and no raw exception/auth material in snapshots.

- [ ] **Step 2: Write failing recovery/race tests**

Cover lost Create response recovered by `recoverCreateOperation`, Join recovered through known ride/member state, absent Create result becoming retryable failure, auth generation change discarding stale completion, and two observers receiving the same controller outcome.

- [ ] **Step 3: Run RED**

```powershell
flutter test test/android_auto/car_ride_coordinator_test.dart
```

Expected: FAIL because coordinator/store are absent.

- [ ] **Step 4: Implement minimal operation journal and serialized coordinator**

Use one Future tail for mutations and a map of operation ID to request hash/result. Persist no full payload, join code, display name, location, query, token, or session. Clear terminal journal entries only after the authoritative controller snapshot is published.

- [ ] **Step 5: Register coordinator in `RideGetherRuntime`**

Pass the runtime's existing auth bootstrap, API, and controller. Do not create replacement clients/controllers.

- [ ] **Step 6: Run GREEN**

```powershell
flutter test test/android_auto/car_runtime_contract_test.dart test/android_auto/car_ride_coordinator_test.dart test/core/runtime/ridegether_runtime_test.dart
```

Expected: all pass.

---

### Task 5: Read-only phone setup gate

**Files:**
- Create: `ridegether_v2/lib/features/android_auto/application/car_phone_setup_gate.dart`
- Create: `ridegether_v2/test/android_auto/car_phone_setup_gate_test.dart`
- Modify: `ridegether_v2/lib/features/android_auto/application/car_ride_coordinator.dart`

**Interfaces:**
- Produces: `CarPhoneSetupGate.readinessFor(CarCommandType)` returning allowed or `phone_setup_required` with stable reason codes; it has status-read methods only.

- [ ] **Step 1: Write failing safety tests**

Assert Create/Join without live location remain eligible; current-location origin/start/navigation/location-sharing are blocked when foreground or background permission is missing; blocked output says `Complete setup on phone`; and no permission/disclosure request method is called.

- [ ] **Step 2: Run RED**

```powershell
flutter test test/android_auto/car_phone_setup_gate_test.dart
```

Expected: FAIL because the gate is absent.

- [ ] **Step 3: Implement read-only readiness and coordinator enforcement**

Reuse existing permission status abstractions where possible. Do not pass a `BuildContext`, show a dialog, or call request APIs from the coordinator.

- [ ] **Step 4: Run GREEN with existing disclosure tests**

```powershell
flutter test test/android_auto/car_phone_setup_gate_test.dart test/navigation/background_location_disclosure_test.dart test/navigation/live_navigation_screen_test.dart
```

Expected: all pass.

---

### Task 6: Dart/native channel adapter

**Files:**
- Create: `ridegether_v2/lib/features/android_auto/infrastructure/android_car_runtime_channel.dart`
- Create: `ridegether_v2/test/android_auto/android_car_runtime_channel_test.dart`
- Modify: `ridegether_v2/lib/core/runtime/ridegether_runtime.dart`

**Interfaces:**
- Produces: `AndroidCarRuntimeChannel.attach(CarRideCoordinator)`, command methods `getSnapshot`/`execute`, and outbound `snapshotChanged` on the two exact channel names from the spec.

- [ ] **Step 1: Write failing channel tests**

Use Flutter binary messenger test handlers. Assert cold `getSnapshot`, command acknowledgement, subsequent snapshot push, detach/re-attach without duplicate subscriptions, unsupported inputs, safe errors, and recursive absence of sensitive keys/values.

- [ ] **Step 2: Run RED**

```powershell
flutter test test/android_auto/android_car_runtime_channel_test.dart
```

Expected: FAIL because the adapter is absent.

- [ ] **Step 3: Implement and attach after runtime initialization**

The adapter installs once in the sole Dart runtime. Before ready, `getSnapshot` returns `runtimeStatus: starting`; mutating commands wait for bootstrap or return the stable bootstrap failure.

- [ ] **Step 4: Run GREEN**

```powershell
flutter test test/android_auto/android_car_runtime_channel_test.dart test/android_auto/car_ride_coordinator_test.dart
```

Expected: all pass.

---

### Task 7: Application-owned Flutter engine and application bridges

**Files:**
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/RideGetherFlutterEngineOwner.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/CarRuntimeBridge.kt`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/RideGetherFlutterEngineOwnerTest.kt`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/CarRuntimeBridgeTest.kt`
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/RideGetherApplication.kt`
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertBridge.kt`
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/integrity/IntegrityBridge.kt`

**Interfaces:**
- Produces: synchronized `RideGetherFlutterEngineOwner.getOrCreate(): FlutterEngine`; fixed private cache ID; `CarRuntimeBridge` last-snapshot observation; idempotent application bridge registration.

- [ ] **Step 1: Write failing pure ownership tests**

Behind small factory/executor/cache interfaces, assert concurrent phone/car calls construct one engine, register generated plugins once, register each application bridge once, execute Dart once, cache once, return identical references, and never create a fallback after startup failure.

- [ ] **Step 2: Write failing bridge tests**

Assert command forwarding, initial `starting` snapshot, monotonic revision filtering, observer removal per car session, safe malformed payload errors, and no sensitive fields accepted into the native snapshot model.

- [ ] **Step 3: Run RED**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "*RideGetherFlutterEngineOwnerTest" --tests "*CarRuntimeBridgeTest"
```

Expected: FAIL because the owner/bridge do not exist.

- [ ] **Step 4: Implement application ownership**

Create/register/cache/execute the default engine once. Install generated plugins and application-context bridges before Dart calls them. Never retain an Activity and never serialize auth data.

- [ ] **Step 5: Make bridge installers idempotent for the owned messenger**

Keep `RideAlertBridge.current()` behavior and Integrity calls intact. Do not move the external-link Activity handler into the application.

- [ ] **Step 6: Run GREEN**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "*RideGetherFlutterEngineOwnerTest" --tests "*CarRuntimeBridgeTest" --tests "*RideAlertProductionContractTest"
```

Expected: all pass.

---

### Task 8: Attach MainActivity without owning the engine

**Files:**
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/MainActivity.kt`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/MainActivityEngineContractTest.kt`

**Interfaces:**
- Consumes: Task 7 engine owner.
- Produces: `provideFlutterEngine(Context)` returns the application engine; host teardown leaves it alive; Activity-only handlers attach/clean up without registering shared bridges.

- [ ] **Step 1: Write failing attachment contract tests**

Assert phone launch requests the application owner, does not execute another entrypoint, repeated Activity destruction/recreation reuses the identical reference, `engine.destroy()` is never called by Activity cleanup, and generated plugins/application bridges remain registered exactly once. Cleanup releases only Activity-scoped handlers.

- [ ] **Step 2: Run RED**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "*MainActivityEngineContractTest"
```

Expected: FAIL against current Activity-owned configuration.

- [ ] **Step 3: Implement shared attachment**

Override the Flutter embedding hooks for an externally created engine. Keep external-link and diagnostics handlers Activity-scoped; avoid base/plugin re-registration for the already configured engine.

- [ ] **Step 4: Run GREEN with engine tests**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "*MainActivityEngineContractTest" --tests "*RideGetherFlutterEngineOwnerTest"
```

Expected: all pass.

---

### Task 9: Android Auto cold start and process-recovery foundation

**Files:**
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarAppService.kt`
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarSession.kt`
- Modify: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarAppServiceTest.kt`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarRuntimeRecoveryTest.kt`

**Interfaces:**
- Consumes: Task 7 owner/bridge and Task 6 Dart channel.
- Produces: car-service startup ensures the shared runtime; each Session subscribes/unsubscribes to snapshots; current screens can invalidate from shared state. No Create/Join template is introduced.

- [ ] **Step 1: Write failing car-only startup tests**

Assert service/session startup asks for the engine with no Activity, a second session reuses it, both receive the latest snapshot, stale revisions are ignored, and destroying one session removes only its observer. Add a headless-start fixture whose Activity-only browser/UI, permission-request, and disclosure dependencies fail the test if invoked; assert all remain untouched through ready state.

- [ ] **Step 2: Write failing process-recovery contract test**

Simulate a new application/owner with stored ride/member identity. Assert the observed ordering is runtime start → auth ready → backend ride validation → ready/terminal snapshot, with transient failure remaining retryable.

- [ ] **Step 3: Run RED**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "*RideGetherCarAppServiceTest" --tests "*RideGetherCarRuntimeRecoveryTest"
```

Expected: FAIL because service/session do not own runtime observation.

- [ ] **Step 4: Implement service/session runtime attachment only**

Ensure the engine before returning a Session, observe revisions for invalidation, and remove observers using Session lifecycle. Preserve the existing navigation screen and all current actions. Do not add Create/Join buttons or screens.

- [ ] **Step 5: Run GREEN**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest --tests "*RideGetherCarAppServiceTest" --tests "*RideGetherCarRuntimeRecoveryTest" --tests "*RideGetherFlutterEngineOwnerTest" --tests "*CarRuntimeBridgeTest"
```

Expected: all pass.

---

### Task 10: Foundation verification and template gate

**Files:**
- Modify only tests/docs if verification exposes a foundation defect.
- Do not create Android Auto Create/Join template files.

**Interfaces:**
- Produces: a reviewed, tested foundation and an explicit GO/NO-GO result for a later template design.

- [ ] **Step 1: Run focused Flutter verification in visible PowerShell**

```powershell
flutter test test/core/runtime test/android_auto test/auth/auth_bootstrap_test.dart test/rides/ride_session_controller_test.dart test/navigation/background_location_disclosure_test.dart
flutter analyze
```

Expected: all tests pass; analyze reports no issues.

- [ ] **Step 2: Run focused Android verification in visible PowerShell**

```powershell
.\android\gradlew.bat -p android :app:testDebugUnitTest
```

Expected: app unit tests pass. Plugin-module Mockito failures are avoided by using the scoped `:app:` task.

- [ ] **Step 3: Run backend/security verification in visible PowerShell**

```powershell
deno fmt --check supabase/functions/ride-api-v2
deno lint supabase/functions/ride-api-v2
deno test --allow-env --allow-read supabase/functions/ride-api-v2
git diff --check
```

Expected: all checks pass. Run Supabase reset/pgTAP only when Docker/Podman is available. Run Gitleaks with redaction under the established security procedure; do not print raw findings.

- [ ] **Step 4: Perform the architecture gate review**

Confirm with evidence: one engine/isolate, one controller, car-only cold start, auth-before-recovery order, no sensitive channel/native storage, Create replay idempotency, Join membership idempotency, permission/disclosure blocking, and process-death recovery. Record **NO-GO** if any item is unproven.

- [ ] **Step 5: Stop before templates**

Produce a concise verification report and a separate proposed template flow for review. Do not implement Android Auto Create/Join UI under this plan.
