# Runtime-Owned Ride Alerts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep one authoritative Realtime/ride-alert pipeline alive in the application-owned Dart runtime so phone backgrounding and DHU reconnect cannot stop message or SOS delivery.

**Architecture:** Add one `RideAlertRuntimeController` owned by `RideGetherRuntimeBootstrap`. It owns the `RideAlertCoordinator` and its dedicated private ride channel for the active ride; phone navigation borrows that coordinator and never disposes it. Existing phone-only test construction retains the current local fallback.

**Tech Stack:** Flutter/Dart, Supabase Realtime, Android method/event channels, Android for Cars App Library, Flutter test.

**Spec:** `docs/RIDEGETHER_MASTER_EXECUTION_PLAN.md` (`RG-001` and `RG-003`), constrained by `docs/superpowers/specs/2026-09-29-android-auto-shared-runtime-design.md`.

## Global Constraints

- Exactly one application-owned Flutter engine/runtime and one authoritative `RideSessionController` per Android process.
- Authentication/session tokens remain in Dart and are never projected to Kotlin, preferences, templates, or logs.
- Production Supabase remains untouched; device validation uses the isolated local stack.
- Preserve current phone navigation, Create/Join/Start/End, message, acknowledgement, and SOS behavior.
- No commit, push, deployment, version bump, release build/upload, or production configuration change.

## Review Focus

- Phone Activity background/destroy must not dispose the runtime alert pipeline.
- DHU reconnect must reattach to current native SOS/message presentation without replaying expired ordinary messages.
- Active-ride identity change must replace the channel/coordinator exactly once; same-user token refresh must not.
- End/leave/logout must terminate the old pipeline and clear its native ride-alert recovery state.
- Screen and runtime event delivery may overlap; event IDs must keep alert/audio effects idempotent.

---

### Task 1: Runtime-owned alert lifecycle

**Files:**
- Create: `.security-staging/publish/ridegether_v2/lib/features/ride_alerts/application/ride_alert_runtime_controller.dart`
- Create: `.security-staging/publish/ridegether_v2/test/ride_alerts/ride_alert_runtime_controller_test.dart`

**Interfaces:**
- Consumes: `RideSessionController`, `RideApi`, `RideAlertPlatform`, and `RealtimeRideChannel Function({required String rideId, required String memberId})`.
- Produces: `RideAlertRuntimeController.start()`, stable `states`/`actions`, `coordinator`, delegate update methods, and `dispose()`.

- [ ] Write failing tests proving an active recovered session creates one coordinator/channel and a remote message/SOS still reaches the platform without a phone widget.
- [ ] Run the focused test and verify RED because `RideAlertRuntimeController` does not exist.
- [ ] Implement the minimum controller: observe session identity/state, serialize replacement/teardown, connect the private channel, merge authoritative state plus event/ack/location broadcasts, and retain one coordinator per ride/member identity.
- [ ] Add RED then GREEN coverage for same-identity refresh, identity replacement, terminal end, reconnect recovery, and overlapping duplicate event IDs.
- [ ] Run the focused test file and confirm all cases pass.

### Task 2: Application-runtime wiring

**Files:**
- Modify: `.security-staging/publish/ridegether_v2/lib/core/runtime/ridegether_runtime.dart`
- Modify: `.security-staging/publish/ridegether_v2/test/core/runtime/ridegether_runtime_test.dart`
- Modify: `.security-staging/publish/ridegether_v2/lib/core/navigation/app_router.dart`

**Interfaces:**
- Consumes: Task 1 `RideAlertRuntimeController`.
- Produces: exactly one runtime controller attached to `AppRouter` and exposed on `RideGetherRuntime`.

- [ ] Write a failing runtime test proving car-only bootstrap starts the alert runtime after auth and ride recovery and reuses the same instance for concurrent starts.
- [ ] Verify RED for missing runtime wiring.
- [ ] Construct the production controller from the existing Supabase client, `RideApi`, `RideSessionController`, and `AndroidRideAlertPlatform`; attach/start it only after authenticated recovery.
- [ ] Verify existing transient auth/ride recovery and headless no-Activity-UI tests remain green.

### Task 3: Phone screen borrows rather than owns alerts

**Files:**
- Modify: `.security-staging/publish/ridegether_v2/lib/features/rides/presentation/live_ride_session_screen.dart`
- Modify: `.security-staging/publish/ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart`
- Modify: `.security-staging/publish/ridegether_v2/test/navigation/live_navigation_screen_test.dart`
- Modify: `.security-staging/publish/ridegether_v2/test/ride_alerts/phone_ride_alert_integration_test.dart`

**Interfaces:**
- Consumes: Task 1 controller via `AppRouter`/`LiveRideSessionScreen`.
- Produces: phone UI subscriptions/delegation to the shared coordinator while retaining local fallback for isolated widget tests/non-runtime construction.

- [ ] Write failing tests proving disposal/background replacement of `LiveNavigationScreen` does not dispose the shared coordinator/channel and a subsequent remote event still reaches the platform.
- [ ] Verify RED against current screen-owned behavior.
- [ ] Use the shared controller for alert state/actions/event merging/location updates; keep screen-owned `AndroidAutoRideProjection` UI attachment but never end/dispose the borrowed coordinator.
- [ ] Keep the existing local coordinator path only when no runtime controller is supplied.
- [ ] Run navigation, phone-alert, Android Auto projection, and runtime focused suites.

### Task 4: Verification and device gate

**Files:**
- Modify evidence/status only after passing: `docs/RIDEGETHER_MASTER_EXECUTION_PLAN.md`

- [ ] Run `flutter analyze` and the affected Flutter suites.
- [ ] Run affected/full Android tests and `git diff --check`.
- [ ] Rebuild/install only the isolated debug APK, preserving production config and app data.
- [ ] Validate: foreground delivery; phone background delivery; DHU restart/reconnect; five-second replacement/no replay; persistent SOS; acknowledgement/resolve; process death recovery.
- [ ] Record redacted evidence and update `RG-003` only if every exit criterion passes.
