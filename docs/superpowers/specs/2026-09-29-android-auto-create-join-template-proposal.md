# Android Auto Prepared Create/Join Design

**Date:** 2026-09-30
**Status:** Approved product design; implementation not started
**Prerequisite:** Shared-runtime and database foundation gate is GO

## Goal

Let the phone prepare and validate a Create or Join operation, then let the rider explicitly hand it to Android Auto for confirmation. Create must enter the waiting room with the phone-selected route and require a separate leader-controlled Start Ride action. Join must enter either the waiting room or the existing active-navigation experience according to the authoritative ride state.

The shared Dart runtime remains the only authority for authentication, ride state, handoff state, execution, and recovery. Kotlin renders a safe projection and submits opaque identifiers; it never receives Supabase credentials or a complete execution payload.

## Scope

Included:

- phone-side preparation and validation for Create and Join;
- explicit **Continue on Android Auto** handoff;
- a 15-minute Car Ready validity period;
- Android Auto summary, confirmation, execution/recovery, waiting-room, and active-navigation states;
- durable process-death recovery;
- stable operation UUIDs and backend replay recovery for Create, Join, and Start Ride; and
- canonical, bounded Android Auto screen navigation.

Excluded from the first release:

- car-side route or place search;
- car-side ride-code entry;
- recent routes/rides, voice input, and limited search;
- Android Auto permission prompts, background-location disclosure, browser flows, or other Activity-only UI;
- changes to the existing active `NavigationTemplate`; and
- release, deployment, or production Supabase work.

## Existing Android Auto configuration

The current source configuration satisfies the Android Auto navigation-category and navigation-template declarations required by the existing `NavigationTemplate`:

- `AndroidManifest.xml` declares `androidx.car.app.NAVIGATION_TEMPLATES`;
- it also declares `androidx.car.app.ACCESS_SURFACE` for the navigation map surface;
- `RideGetherCarAppService` is exported and declares the `androidx.car.app.CarAppService` action and `androidx.car.app.category.NAVIGATION` category;
- the application points `com.google.android.gms.car.application` to `res/xml/automotive_app_desc.xml`;
- the descriptor declares `<uses name="template" />`;
- `androidx.car.app.minCarApiLevel` is 5;
- the application depends on `androidx.car.app:app:1.7.0`; and
- `RideGetherNavigationScreen` returns `NavigationTemplate` for active navigation.

These declarations match the Android navigation-app requirements for accessing `NavigationTemplate`. The source-level result does not replace Play review or a Play-installed real-vehicle test. References: [Build a navigation app](https://developer.android.com/training/cars/apps/navigation), [Set up a Car App Library project](https://developer.android.com/training/cars/apps/library/set-up-project), and [template restrictions](https://developer.android.com/training/cars/apps/library/template-restrictions).

## Authority and ownership

`RideGetherRuntime` owns exactly one `CarPreparedOperationController` alongside the existing single `RideSessionController` and `CarRideCoordinator`.

`CarPreparedOperationController` owns:

- the current validated phone draft;
- the current car handoff, if any;
- the full Create or Join execution payload;
- the handoff clock and expiry decision;
- execution phase and stable operation UUID;
- recovery of unresolved Create, Join, and Start operations; and
- invalidation and terminal cleanup.

`CarRideCoordinator` continues to serialize native commands and publish `CarRuntimeSnapshot`. It delegates prepared-operation commands to `CarPreparedOperationController` and delegates authoritative ride mutations to `RideSessionController`/`RideApi`.

Android Auto owns one stable, non-secret execution UUID per logical native confirmation. The UUID is created once when the rider confirms Create, Join, or Start Ride and is reused unchanged for host retries and recovery. Dart validates it, persists it before dispatch, and forwards it to `ride-api-v2`.

## Phone drafts and car handoffs

A phone draft and a car handoff are separate objects.

### Phone draft

A validated draft contains:

- a Dart-generated draft UUID and monotonically increasing revision;
- the authenticated user UUID that validated it;
- Create or Join type;
- the complete validated payload retained in Dart-owned app-private storage;
- a safe display summary; and
- validation time and validation evidence.

Create preparation includes display name, origin, destination, travel mode, and the selected `RouteCandidate`. The phone obtains route candidates without creating a ride. Join preparation includes display name, normalized ride code, and a preview of the current ride state.

The normal phone Create and Join actions remain available. The Android Auto path is an additional explicit path:

- Create details -> validate route options -> select route -> **Continue on Android Auto**.
- Join details -> validate/preview ride -> **Continue on Android Auto**.

Editing an input increments the draft revision, revokes any handoff derived from the older revision, and makes the draft unvalidated until validation succeeds again.

### Handoff

Selecting **Continue on Android Auto** creates:

- a new handoff UUID;
- the validated draft UUID and revision;
- `ready_at` from the injected clock;
- `expires_at = ready_at + 15 minutes`; and
- state `carReady`.

Only `carReady` is projected to Android Auto. Validation alone never displays an operation on the car.

Cancelled, expired, and invalidated are outcomes of a specific handoff UUID. They do not delete an otherwise-valid phone draft. The rider may explicitly hand the same valid draft to the car again; the new handoff receives a new UUID and a fresh 15-minute `expires_at`. A changed draft must be revalidated first.

Only one car handoff may exist at a time. A newer handoff supersedes and invalidates the previous handoff.

## Durable Dart persistence

The authoritative draft/handoff/execution record is stored by a Dart-owned app-private store with a versioned JSON schema. The production implementation may use the existing `SharedPreferences` dependency, but Kotlin must not read this namespace and the record must never be copied wholesale to a platform channel.

The persisted record contains enough information to restore safely after Android process death:

- draft UUID, revision, type, and authenticated user UUID;
- complete validated Create or Join input;
- selected route candidate or normalized join code;
- safe summary;
- validation evidence;
- handoff UUID, `ready_at`, and `expires_at` when handed off;
- execution UUID, request hash, operation type, and phase after confirmation;
- known ride/member identifiers from a confirmed server result; and
- the latest normalized failure code and retryability.

It must not contain an access token, refresh token, authorization header, password, service credential, or native permission result.

On startup the runtime restores Supabase authentication first. While restoration is unresolved, no prepared operation is exposed or executed. A transient restoration failure remains retryable and must not create a new anonymous identity or destroy the persisted operation. After authentication succeeds:

- the same authenticated user may continue, including after a normal token refresh;
- logout, a different user UUID, authorization loss, or another material security-context change invalidates the handoff;
- the backend revalidates the relevant ride/route before first execution; and
- any unresolved execution is recovered before a retry is sent.

Terminal execution state is cleared only after the corresponding authoritative waiting-room/active-ride snapshot has been published and recovery no longer needs the record. Cancelled, expired, or invalidated handoff data is cleared while the independent valid phone draft is retained.

## State machine

```mermaid
stateDiagram-v2
    [*] --> Draft
    Draft --> Validated: phone validation succeeds
    Validated --> Draft: relevant input changes
    Validated --> CarReady: Continue on Android Auto

    CarReady --> Cancelled: phone or car cancels
    CarReady --> Expired: expires_at reached
    CarReady --> Invalidated: draft, identity, authorization, or ride validity changes
    CarReady --> Executing: car confirms and final checks pass

    Executing --> RetryableFailure: result unresolved or transient failure
    RetryableFailure --> Executing: resolve/retry same operation UUID
    Executing --> WaitingRoom: definitive Create success
    Executing --> WaitingRoom: definitive Join success for waiting ride
    Executing --> ActiveRide: definitive Join success for active ride
    Executing --> Invalidated: definitive terminal server rejection

    WaitingRoom --> StartingRide: leader selects Start Ride
    StartingRide --> RetryableFailure: Start result unresolved
    StartingRide --> ActiveRide: definitive Start success
    StartingRide --> Invalidated: definitive terminal Start rejection
```

Expiry is checked whenever the handoff is read and again immediately before the first server mutation. If expiry wins before dispatch, execution is forbidden. Once a request is durably marked executing and may have reached the server, expiry cannot create a replacement request; recovery resolves the same operation UUID.

No unresolved Create, Join, or Start operation may generate a new execution UUID. Recovery first queries the backend operation record. Only a definitive terminal server result may move the UI to Waiting Room, Active Ride, or Invalidated.

An unresolved Start record explicitly persists `operationType = start`. Recovery and retry reuse the identical Start UUID and dispatch only through typed Start recovery; the record can never be interpreted as Create or Join.

## Immediate invalidation rules

A Car Ready handoff is invalidated when:

- any relevant Create route/input changes;
- the Join code or Join input changes;
- the authenticated user logs out or changes;
- authorization for the operation is lost;
- another material identity/security-context change makes the operation invalid;
- the ride changes so the operation is no longer valid;
- route or code validation no longer succeeds;
- the phone cancels;
- the car cancels before dispatch; or
- a newer handoff supersedes it.

A same-user Supabase access-token or refresh-token rotation is not an invalidation. Token values are neither stored in the prepared operation nor sent to Kotlin.

Cancellation is accepted in Car Ready and confirmation states. After execution is durably dispatched, the operation is resolved rather than cancelled because the server may already have committed it.

## Final validation and server operations

### Create

The existing `route_options` action depends on an existing ride. The implementation therefore adds an authenticated route-preview action to `ride-api-v2` that accepts validated origin, destination, and travel mode without creating a ride.

Immediately before first Create dispatch, Dart checks local expiry/user/revision and the server validates the selected route against the current route inputs. Create then uses one transactional backend operation that creates:

- the ride;
- the leader membership and access row; and
- the selected active route.

The independent client-operation journal hashes the complete request, including the route candidate. Exact replay returns the original ride/member/route. A different request with the same UUID returns `operation_id_conflict`. Create success always yields a waiting ride with the phone-selected active route; it never starts the ride.

### Join

Immediately before first Join dispatch, Dart checks expiry/user/revision and previews the ride code again. The server operation journal records the Join operation UUID and terminal result. Recovery resolves the journal first; it never guesses from a transient client failure.

Definitive Join success is routed from the authoritative returned ride state:

- waiting ride -> Waiting Room;
- active ride -> existing Active Navigation.

### Start Ride

Start is a separate leader-controlled action in the waiting room with its own execution UUID. The final check requires:

- the caller is still the leader;
- the ride is still waiting;
- the selected route is still active;
- required location/disclosure setup is complete; and
- the operation has not already reached a terminal journal state.

The Start journal makes exact replay return the authoritative already-active ride. A conflicting hash or operation type is terminal. Create and Start UUIDs are never shared.

The existing phone Start path remains valid without an Android Auto operation UUID. If phone Start and Android Auto Start race, the backend transition is atomic and idempotent at the ride-state boundary: exactly one caller performs the waiting-to-active transition, no transition side effect is duplicated, and both surfaces refresh to the same authoritative Active Ride. Android Auto still retains and reuses its own Start UUID for replay and recovery.

The existing `ride_client_operations` table currently accepts only Create. A new migration must extend it for Join and Start recovery without weakening user isolation, retention, account cleanup, or ride-deletion independence. This migration must pass the same isolated/local PostgreSQL gate before any production deployment.

## Native channel contract

The protocol version is incremented because the command and snapshot shapes change.

Native commands:

- `confirmPreparedOperation(handoffId, draftRevision)` with the stable Create/Join execution UUID in the command envelope;
- `cancelPreparedOperation(handoffId, draftRevision)`;
- `resolveOperation(handoffId, draftRevision)` reusing the existing execution UUID; and
- `startRide(rideId)` with a separate stable Start execution UUID.

Direct native Create/Join payload commands and native route selection are removed from the car path. Kotlin never sends display names, coordinates, route tokens, encoded polylines, or join codes back to Dart for execution.

`CarRuntimeSnapshot` gains a safe `preparedOperation` projection:

- handoff UUID and draft revision;
- kind and state;
- `expires_at`;
- concise Create or Join summary;
- execution UUID/type/status when recovery is active;
- safe error code and retryability; and
- allowed actions.

The projection contains no auth material or complete execution payload. Snapshot revisions remain monotonic and stale native snapshots/actions are rejected.

## Android Auto templates and canonical stack

The car session has one non-active root, `RideGetherCarFlowScreen`, which always returns `PaneTemplate`. Starting/restoring, no-handoff, Car Ready confirmation, executing/recovery, invalid/expired, and waiting-room states are content refreshes of that one screen. Transient states are not pushed as new screens.

The canonical stacks are:

- non-active or waiting: `[RideGetherCarFlowScreen]`;
- active ride: `[RideGetherCarFlowScreen, RideGetherNavigationScreen]`.

Before entering Active Ride, the session pops/removes obsolete noncanonical screens and pushes exactly one existing `RideGetherNavigationScreen`. When Waiting Room becomes authoritative, it returns to the flow root and refreshes it. Back navigation can expose only the current flow root; it can never reveal a stale Create/Join confirmation.

The root pane renders:

- **Starting/restoring:** concise progress with no mutation action;
- **No handoff:** “Prepare a ride on your phone”;
- **Phone setup required:** “Complete setup on phone”;
- **Create Car Ready:** route summary, **Create ride**, and **Cancel**;
- **Join Car Ready:** ride/status summary, **Join ride**, and **Cancel**;
- **Executing/recovery:** disabled progress content; Retry only for a retryable unresolved operation and always with the same UUID;
- **Expired/invalid:** short direction to revalidate and hand off again from the phone; and
- **Waiting Room:** ride code, route summary, rider count/status, leader-only **Start Ride**, or “Waiting for the leader to start”.

All root content changes preserve `PaneTemplate`, so refreshes do not switch template type. The stack remains at depth one or two, below the host limit of five.

## Phone/car synchronization

- Phone and car observe the same controller state in the one Dart runtime.
- Phone draft edits synchronously revoke the associated handoff before new validation begins.
- A phone-side Create or Join consumes/cancels any pending car handoff before dispatch.
- Car confirmation is serialized with phone mutations by `CarRideCoordinator`.
- A newer snapshot revision supersedes older car UI state.
- The car can attach after cold start and receives the restored current snapshot immediately.
- If no car is connected, Car Ready remains available until `expires_at` or explicit cancellation.
- An active ride established by any path clears an unrelated prepared handoff.

## Failure behavior

- Transient auth restore: hide actions, retain durable operation, show retryable restore state, and never create an anonymous replacement identity.
- Handoff expired/stale: reject confirmation locally and publish Expired/Invalidated.
- Route changed or no longer valid: invalidate Create and return the rider to phone validation.
- Ride ended/not found/full/forbidden: terminal Join invalidation.
- Unknown mutation result: enter Retryable Failure and resolve the same backend operation UUID before sending any retry.
- Runtime/channel failure: show a safe code/message; do not expose raw exceptions.
- Create success with delayed client response: recover ride/member/route from the journal and enter Waiting Room.
- Start success with delayed client response: recover the active ride and enter Active Navigation.
- Phone setup missing: do not request permission or show disclosure on car; show **Complete setup on phone**.

## Test strategy

### Dart

- deterministic 15-minute clock, no silent extension, and final pre-dispatch expiry check;
- phone draft/handoff separation and new UUID on re-handoff;
- edit/supersede/cancel/auth/authorization/ride invalidation;
- same-user token refresh preservation;
- durable Car Ready and unresolved execution recovery after process death;
- no anonymous identity creation after transient auth restore failure;
- identical UUID across Retryable Failure -> Executing;
- Create route preview, atomic Create-with-route, and waiting-room result;
- Join waiting versus active routing;
- separate Create and Start UUIDs and leader-only Start;
- phone/car mutation serialization; and
- recursive absence of secrets from snapshots/channel values.

### Backend/database

- route preview validates inputs without creating a ride;
- Create atomically persists the selected route;
- exact/conflicting/user-isolated replay for Create, Join, and Start;
- operation recovery before retry;
- retention, ride-deletion independence, and account cleanup;
- existing phone Create/Join/route behavior remains valid; and
- full migration sequence plus pgTAP in an isolated/local database.

### Android

- snapshot-to-pane rendering for every non-active state;
- stable native UUID reuse across callbacks and retries;
- canonical stack depth and removal of obsolete confirmation/execution state;
- Back never reveals an actionable stale confirmation;
- waiting leader/nonleader action differences;
- waiting Join and active Join transitions;
- existing `NavigationTemplate` remains the active screen;
- cold start and process recovery without Activity-only UI; and
- manifest/navigation-category contract assertions.

## Delivery gate

Template implementation may begin only after this specification and its implementation plan are approved. A subsequent production deployment requires separate approval and must include isolated/local validation of the new operation-journal migration. No template implementation, commit, push, version bump, Play upload, or production Supabase change is part of this design step.
