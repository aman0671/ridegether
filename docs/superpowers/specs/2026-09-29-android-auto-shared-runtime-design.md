# Android Auto Shared Runtime Design

**Date:** 2026-09-29

**Status:** Approved architecture; implementation pending plan review

## Purpose

Give Android Auto a reliable authenticated connection to RideGether's existing Dart business logic when the phone activity is open, closed, or not yet created in the current Android process. This foundation must exist before Android Auto Create Ride or Join Ride templates are implemented.

## Scope

This work owns Flutter-engine lifecycle, Dart runtime bootstrap, the native/Dart car contract, authentication and ride recovery, operation deduplication, and phone-setup gating. It does not add Create/Join car templates, change Android Auto navigation templates, deploy `ride-api-v2`, bump the app version, build/upload a release, or change normal user authentication.

## Invariants

- Exactly one application-owned `FlutterEngine` and Dart isolate exist per Android process.
- `MainActivity` and every `CarAppService` session use that same engine.
- Supabase Auth, `RideApi`, `RideSessionController`, and authoritative ride state remain in Dart.
- Kotlin receives no access token, refresh token, service credential, or Supabase session object.
- No new code copies authentication material into SharedPreferences, templates, logs, method-channel payloads, or recovery records. Supabase keeps responsibility for its existing SDK-managed session persistence.
- Android Auto can start the shared engine before `MainActivity` has existed.
- Car commands never request or bypass location permissions or the background-location disclosure.
- Create/Join car templates remain blocked until the shared-runtime and coordinator gates pass.
- One logical Android Auto action owns one stable non-secret UUID created on the native side; host retries reuse it, and Dart validates and forwards it unchanged.

## Architecture

```mermaid
flowchart LR
    Phone[MainActivity] --> Owner[RideGetherApplication\nFlutterEngine owner]
    Car[CarAppService / Sessions] --> Owner
    Owner --> Engine[Single cached FlutterEngine]
    Engine --> Runtime[RideGetherRuntime]
    Runtime --> Auth[Supabase Auth + AuthBootstrap]
    Runtime --> API[RideApi]
    Runtime --> Session[One RideSessionController]
    Runtime --> Coordinator[CarRideCoordinator]
    Coordinator <--> Bridge[CarRuntime channels]
    Bridge <--> Car
    Session --> Router[Phone AppRouter]
```

The application lazily constructs and caches one engine. Starting the car service starts the same default Dart entrypoint used by the phone. Flutter supports a pre-warmed cached engine running without a view; when `MainActivity` appears it attaches to the already-running engine. The engine outlives activity and car-session lifecycles and is destroyed only with the Android process.

## FlutterEngine ownership and lifecycle

`RideGetherApplication` exposes a synchronized, idempotent `getOrCreateFlutterEngine()` operation. The first caller constructs the engine, registers plugins and application-scoped bridges once, caches it under a fixed private ID, then executes the default Dart entrypoint once. Concurrent callers receive the same instance.

The owner records only lifecycle state such as `notStarted`, `starting`, `running`, or `failed`; it never stores Dart auth/session data. An engine-start failure is terminal for that owner instance and exposed as a safe runtime error rather than causing a second engine to be created.

Android component teardown never destroys the engine. Process death is the cleanup boundary. A new process creates a new application, engine, and Dart runtime and follows the recovery sequence below.

## RideGetherApplication responsibilities

`RideGetherApplication` becomes the only engine factory and cache owner. It:

- serializes engine creation;
- registers generated Flutter plugins exactly once;
- installs application-context bridges that do not require an Activity;
- installs `RideAlertBridge`, `IntegrityBridge`, and the new `CarRuntimeBridge` on the owned messenger before Dart begins issuing calls;
- executes the default Dart entrypoint once; and
- exposes the same engine to `MainActivity` and `RideGetherCarAppService`.

Activity-only work, such as launching an external browser and UI diagnostics, remains attached to the current `MainActivity` and must release Activity references on detach.

## MainActivity attachment

`MainActivity.provideFlutterEngine` returns the application-owned engine. The Activity does not create, cache, execute, or destroy an engine. Its configuration hook installs only Activity-scoped handlers and must not re-register application bridges or plugins. Destroying/recreating the Activity detaches and reattaches the Flutter view while Dart authentication and ride state continue in the shared runtime.

## Android Auto cold-start sequence

1. Android creates `RideGetherApplication` and binds `RideGetherCarAppService`.
2. The service asks the application for the shared engine before creating a car session.
3. The owner registers plugins/bridges and runs the default Dart entrypoint once.
4. The car bridge reports `starting` until Dart installs its command handler.
5. Dart builds `RideGetherRuntime`, restores authentication, then performs ride recovery.
6. `CarRideCoordinator` publishes a monotonic snapshot.
7. The car session observes snapshots and invalidates its current screen as state changes.

No Activity is required for steps 1–7. The initial car UI remains the existing safe surface until separate Create/Join template work is approved.

## Dart runtime initialization

`main.dart` delegates construction to `RideGetherRuntime.bootstrap()`. The runtime owns one instance each of configuration, Supabase client, `AuthBootstrap`, `RideApi`, `AccountController`, `RideSessionController`, `AppRouter`, and `CarRideCoordinator`. `AppRouter` and the coordinator receive the same `RideSessionController`; neither may create a replacement independently.

Initialization phases are explicit:

1. validate compile-time configuration;
2. initialize Supabase and restore its SDK-managed session;
3. call `AuthBootstrap.ensureAuthenticatedUserId()` so an existing linked/guest identity is restored or a guest identity is created;
4. recover pending safe operation metadata;
5. read native ride/member recovery identity;
6. validate that identity through `RideSessionController.restoreActiveRide`;
7. construct/publish the ready snapshot; and
8. call `runApp` using the runtime's router.

Failures produce a bounded coordinator state and retry path. They do not construct a second runtime.

## CarRideCoordinator responsibilities

`CarRideCoordinator` is Dart-only and sits above existing repositories/controllers. It:

- converts runtime, auth, session, safety-gate, and operation state into immutable snapshots;
- validates protocol versions, command types, operation IDs, and payloads;
- serializes mutating commands;
- deduplicates repeated operation IDs in-process;
- delegates Create/Join and later route actions to the shared `RideSessionController`/`RideApi`;
- publishes revisions only after state changes;
- maps exceptions to stable safe error codes without raw exception text;
- restores ambiguous Create/Join results after process death; and
- never owns or serializes Supabase credentials.

Place search and route selection remain Dart API operations. Template-specific navigation between screens remains Kotlin UI work in a later project.

## Method-channel contract

Protocol version `1` uses two application-scoped method channels:

- `app.ridegether.mobile/car_runtime_commands`: Kotlin calls Dart.
- `app.ridegether.mobile/car_runtime_state`: Dart calls Kotlin.

Commands:

- `getSnapshot({protocolVersion: 1})`
- `execute({protocolVersion: 1, operationId, type, payload})`

Foundation command types are `retryBootstrap`, `createRide`, `joinRide`, `selectRoute`, and `startRide`. Place search/resolve may use the same envelope but cannot mutate ride state. Unsupported versions/types return stable errors.

Dart publishes `snapshotChanged(snapshot)`. Native observers receive the last snapshot immediately on subscription. Channel values contain JSON-compatible primitives only. Authentication headers, sessions, JWTs, provider data, stack traces, and raw backend errors are forbidden.

## State snapshot

Every snapshot contains:

```text
protocolVersion: 1
revision: monotonically increasing integer
runtimeStatus: starting | restoring | ready | blocked | error
authStatus: restoring | anonymous | linked | error
rideStatus: none | waiting | active | ended | error
ride: null or { rideId, joinCode, memberId, role, rideStatus,
                originName, destinationName, activeRouteAvailable }
operation: null or { operationId, type,
                     status: pending | succeeded | failed,
                     errorCode, retryable }
phoneSetup: { required, reasons[], message }
availableActions: string[]
```

The exact phone-setup message is **Complete setup on phone**. `availableActions` is derived in Dart, so native templates cannot offer a command that auth, ride state, role, or safety policy forbids.

## Authentication restoration

The runtime waits for Supabase initialization and `AuthBootstrap` before accepting mutating commands. Existing linked/password/magic-link sessions and anonymous guest sessions use their current behavior. Android Auto does not implement login, receive credentials, or choose identities.

An auth change invalidates queued commands before another identity can execute them. If the identity changes during an active mutation, the result is discarded unless it belongs to the current auth generation. The coordinator publishes `auth_changed`; native code shows a safe retry/phone action.

## Ride recovery

Native recovery storage continues to contain only `rideId` and `memberId`. After auth restoration, Dart calls `restoreActiveRide(rideId, memberId)`, which validates membership and current ride state through `ride-api-v2`. Terminal `ride_not_found`, `not_a_member`, or member mismatch clears the scoped recovery identity. Transient network errors retain it and publish a retryable recovery state.

The recovered controller is the same instance observed by the phone router and car coordinator.

## Operation IDs and idempotency

Every logical Android Auto mutation receives one UUID from the native action owner. Retries caused by repeated host callbacks, template invalidation, or a temporarily disconnected channel reuse that UUID. Dart validates it, binds it to the normalized command hash, forwards it unchanged, keeps one in-flight Future/result per ID, and serializes mutations. Reusing an ID with a different command or payload hash returns `operation_id_conflict`. Non-car Dart callers may use the same Dart operation-ID utility when they do not have a native action owner.

Join remains backend-idempotent through the existing one-membership/reactivation behavior. Create gains backend deduplication in `ride-api-v2`: the create request includes `operationId`; a small independent `ride_client_operations` table stores user, operation ID, type, request hash, status, and result identifiers. An exact replay returns the original result; a mismatched replay is rejected. Operation rows are not ride-scoped and therefore survive normal ended-ride deletion. Retention and account-deletion cleanup are explicit. No additional Edge Function is introduced.

Dart persists only minimal pending-operation metadata needed for cold recovery: operation ID, operation type, request hash, and known ride ID/member ID. It stores no token, join code, place query, location, display name, or complete command payload. After process death, a Create operation is resolved through a small `ride-api-v2` operation-status action; Join recovery validates the known ride/member through normal state recovery. Missing server results become a retryable failed operation rather than silently starting another mutation.

## Location and disclosure gating

Create/Join may proceed only for steps that do not require live location. Current-location origin, starting navigation, and location sharing require the existing foreground/background permission and prominent-disclosure flow.

The coordinator's car safety gate is read-only: it checks readiness but never invokes a permission request or disclosure. If setup is incomplete, the command returns `phone_setup_required`, `availableActions` excludes the unsafe action, and `phoneSetup` contains **Complete setup on phone**. The phone performs the existing disclosure and Android permission UI after a deliberate phone action.

## Failure states

- Engine initialization failure: one safe `runtime_unavailable` state; never create a fallback engine.
- Configuration failure: `configuration_error`, no secret/config value included.
- Authentication failure: `auth_restore_failed`, retryable when appropriate.
- Recovery network failure: preserve scoped recovery identity and expose retry.
- Terminal ride recovery failure: clear scoped recovery identity and publish `rideStatus: ended` or `none`.
- Unsupported protocol/command: `unsupported_protocol` or `unsupported_command`.
- Repeated/mismatched operation: return prior result or `operation_id_conflict`.
- Car host disconnect: keep Dart runtime/controller alive; remove only that native observer.
- Activity recreation: reattach UI to the same engine/controller.

## Concurrency and race prevention

- Application engine creation is synchronized and idempotent.
- Dart bootstrap has one shared Future; all callers await it.
- Coordinator mutation processing is a serial queue.
- Auth and recovery generations discard stale completions.
- Operation IDs deduplicate host retries and template callback repetition.
- Snapshot revisions let native observers ignore stale delivery.
- Multiple car sessions observe one coordinator; they do not own controllers.
- Phone actions and car actions converge through the same `RideSessionController` operation guard and backend state.

## Testing strategy

Tests must prove:

- concurrent phone/car engine requests create and execute exactly one engine;
- `MainActivity` detach does not destroy the engine;
- repeated Activity destruction/recreation never destroys the engine and generated plugins/application bridges register exactly once;
- a car-only cold start reaches a ready anonymous or linked snapshot;
- car-only headless startup does not invoke browser launch, Activity UI, permission prompts, or disclosure flows;
- channel payloads and snapshots contain no auth material;
- auth restore completes before ride recovery or commands;
- a transient Supabase session-restore failure cannot create a replacement anonymous identity;
- process recovery validates ride/member identity and preserves transient failures;
- duplicate Create/Join operation IDs execute once and mismatched reuse fails;
- backend Create replay returns the original ride while Join preserves one membership;
- phone and car observe the identical controller state;
- missing permission/disclosure produces `phone_setup_required` without requesting either;
- engine/bootstrap/channel/host failures map to stable safe states; and
- existing phone startup, account auth, ride recovery, alerts, and Android Auto navigation tests stay green.

Real-device validation later requires a Play-installed build, Android Auto DHU, phone-process termination, cold car launch, and permission/disclosure checks. It remains separate from this design/plan review.

## Existing files to modify

- `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/RideGetherApplication.kt`
- `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/MainActivity.kt`
- `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarAppService.kt`
- `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarSession.kt`
- `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertBridge.kt`
- `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/integrity/IntegrityBridge.kt`
- `ridegether_v2/lib/main.dart`
- `ridegether_v2/lib/core/navigation/app_router.dart`
- `ridegether_v2/lib/features/rides/application/ride_session_controller.dart`
- `ridegether_v2/lib/features/rides/data/ride_api.dart`
- `ridegether_v2/supabase/functions/ride-api-v2/handler.ts`
- focused existing Flutter, Deno, and Kotlin tests for those files

## New files/classes

- `lib/core/runtime/ridegether_runtime.dart` — one bootstrapped Dart dependency container.
- `lib/features/android_auto/domain/car_runtime_contract.dart` — versioned commands, responses, and snapshots.
- `lib/features/android_auto/application/car_ride_coordinator.dart` — serialization, snapshots, recovery, and safe errors.
- `lib/features/android_auto/application/car_phone_setup_gate.dart` — read-only permission/disclosure readiness.
- `lib/features/android_auto/data/car_pending_operation_store.dart` — minimal non-secret operation journal.
- `lib/features/android_auto/infrastructure/android_car_runtime_channel.dart` — Dart channel adapter.
- `android/.../RideGetherFlutterEngineOwner.kt` — synchronized engine factory/cache owner.
- `android/.../auto/CarRuntimeBridge.kt` — application-scoped native channel endpoint and observers.
- focused unit tests for every class above.
- one Supabase migration adding the independent operation table, Create deduplication, retention/account-cleanup behavior, and operation lookup.

## Incremental migration order

1. Add the versioned Dart contract and pure tests.
2. Extract `RideGetherRuntime` without changing phone behavior.
3. Add backend Create operation idempotency and recovery lookup.
4. Add coordinator, operation journal, and safety gate with fake dependencies.
5. Add the Dart channel adapter.
6. Add the application engine owner and application-scoped bridges.
7. Attach `MainActivity` to the owned engine.
8. Start/observe the runtime from `CarAppService` and `Session` without adding Create/Join templates.
9. Run focused and full regression/security checks.
10. Review the passing foundation before designing/implementing car templates.

## References

- [Flutter cached engine guidance](https://docs.flutter.dev/add-to-app/android/add-flutter-screen)
- [FlutterActivity engine hooks](https://api.flutter.dev/javadoc/io/flutter/embedding/android/FlutterActivity.html)
- [Android for Cars service and session lifecycle](https://developer.android.com/training/cars/apps/library/lifecycles)
