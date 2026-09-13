# RideGether V2 Stage 3 — Private Realtime, Rider Markers, and Safety Events Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add private ride-scoped realtime location sharing, live rider markers, latest-location recovery, route-aware left-behind alerts, Regroup, SOS, and resilient stale/connectivity states.

**Architecture:** Use a private Supabase Realtime Broadcast topic `ride:<rideId>:live` for 2–3 second ephemeral state and overwrite `last_locations` through authenticated backend calls every 10–15 seconds. Realtime authorization is tied to `ride_access`; the app never treats a guessed ride ID as authorization.

**Tech Stack:** Flutter, Supabase Realtime Broadcast, existing `ride-api`, Postgres RLS, Google Navigation marker APIs through the Stage-2 infrastructure adapter.

**Spec:** `docs/superpowers/specs/2026-09-13-ridegether-v2-design.md`

## Global Constraints

- Private channels only for live rider state.
- High-frequency location is ephemeral.
- `last_locations` remains latest-only and is cleared at ride end.
- Left-behind uses canonical route progress, not straight-line distance.
- Regroup and SOS require explicit user action.
- Raw realtime/backend errors are converted to product states.

---

### Task 1: Add private Realtime authorization policy

**Files:**
- Create: `supabase/migrations/20260913_realtime_ride_authorization.sql`
- Test: `supabase/tests/realtime_authorization.sql`

**Interfaces:**
- Produces: members in `ride_access` may send/receive private messages only on their own `ride:<ride_id>:live` topic.

- [ ] Write SQL tests showing member access succeeds and non-member access fails.
- [ ] Add RLS policies on `realtime.messages` that parse the ride UUID from `realtime.topic()` and require an `exists` row in `public.ride_access` for `auth.uid()`.
- [ ] Apply migration and re-run tests.
- [ ] Keep public channel access disabled for this app's production configuration.
- [ ] Commit.

### Task 2: Build typed realtime channel adapter

**Files:**
- Create: `lib/features/realtime/domain/live_rider_state.dart`
- Create: `lib/features/realtime/data/realtime_ride_channel.dart`
- Test: `test/realtime/realtime_ride_channel_test.dart`

**Interfaces:**
- Produces:

```dart
abstract interface class RealtimeRideChannel {
  Stream<LiveRiderState> get riderStates;
  Stream<RideRealtimeEvent> get events;
  Future<void> connect(String rideId);
  Future<void> publishState(LiveRiderState state);
  Future<void> publishEvent(RideRealtimeEvent event);
  Future<void> disconnect();
}
```

- [ ] Write serialization/deserialization tests including route version and timestamps.
- [ ] Create a private channel with topic `ride:<rideId>:live`.
- [ ] Broadcast state under event name `rider_state` and group events under `ride_event`.
- [ ] Ignore malformed or stale payloads rather than crashing the navigation screen.
- [ ] Commit after tests pass.

### Task 3: Publish live state and persist latest snapshots at separate cadences

**Files:**
- Create: `lib/features/realtime/application/live_state_publisher.dart`
- Modify: `lib/features/rides/data/ride_api.dart`
- Test: `test/realtime/live_state_publisher_test.dart`

**Interfaces:**
- Broadcast interval: 2.5 seconds while active and location is available.
- Snapshot interval: 12 seconds via existing `location` Edge Function action extended with route progress/state/version.

- [ ] Write fake-clock tests proving broadcasts happen at 2.5 s and DB snapshots at 12 s without one triggering the other.
- [ ] Include `memberId, latitude, longitude, speedMps, headingDeg, accuracyM, routeProgressM, navigationState, routeVersion, recordedAt` in the live payload.
- [ ] Extend backend `location` action to accept and validate `routeProgressM`, `navigationState`, and `routeVersion` before upsert.
- [ ] Stop both loops immediately when ride ends or user leaves.
- [ ] Commit.

### Task 4: Render other riders as markers on the navigation map

**Files:**
- Extend: `lib/features/navigation/application/navigation_service.dart`
- Modify: `lib/features/navigation/infrastructure/google_navigation_service.dart`
- Create: `lib/features/realtime/application/group_overlay_controller.dart`
- Test: `test/realtime/group_overlay_controller_test.dart`

**Interfaces:**
- Add service methods:

```dart
Future<void> upsertRiderMarker(RiderMarkerState marker);
Future<void> removeRiderMarker(String memberId);
```

- [ ] Test one marker per member ID, position updates replace rather than duplicate, and own member ID is not rendered as a second marker.
- [ ] Use Google Navigation map marker APIs only inside infrastructure.
- [ ] Distinguish leader, normal rider, stale rider, and SOS rider with separate RideGether marker state; visual assets remain local app assets.
- [ ] Commit after tests pass.

### Task 5: Implement freshness and reconnect state machine

**Files:**
- Create: `lib/features/realtime/application/rider_freshness.dart`
- Test: `test/realtime/rider_freshness_test.dart`

**Interfaces:**
- Produces `live`, `delayed`, `locationStale`.

- [ ] Test 0–10 seconds => live, 10–30 => delayed, over 30 => stale.
- [ ] Add 3-second debounce before changing displayed status so jitter does not flicker the UI.
- [ ] On channel reconnect, fetch `state` first, apply latest route version and snapshots, then resume publishing.
- [ ] Show `Connection lost — navigation continues.` for local realtime disconnect while keeping Google Navigation running.
- [ ] Commit.

### Task 6: Implement left-behind persistence and hysteresis

**Files:**
- Create: `lib/features/safety/application/left_behind_detector.dart`
- Test: `test/safety/left_behind_detector_test.dart`

**Interfaces:**
- Input: leader progress, rider progress, rider navigation state, threshold, timestamps.
- Output: `none`, `privateEarlyWarning`, `leaderWarning`, `clearWarning`.

- [ ] Test early warning at 75% of threshold.
- [ ] Test leader warning only after 25 continuous seconds beyond threshold.
- [ ] Test warning clears only after gap falls below 70% of threshold for 10 seconds.
- [ ] Test `offRoute` suspends gap alerts.
- [ ] Test stale location never creates a new falling-behind warning.
- [ ] Implement as a pure state machine with injected time.
- [ ] Commit.

### Task 7: Persist and broadcast Regroup/SOS events

**Files:**
- Create: `lib/features/safety/domain/ride_event.dart`
- Create: `lib/features/safety/application/safety_event_controller.dart`
- Modify: `lib/features/rides/data/ride_api.dart`
- Modify: `lib/features/navigation/presentation/group_controls_bar.dart`
- Test: `test/safety/safety_event_controller_test.dart`

**Interfaces:**
- `requestRegroup()` persists `regroup` and broadcasts matching realtime event.
- `triggerSos()` persists `sos` and broadcasts matching realtime event.

- [ ] Write tests that failed persistence prevents a false success UI.
- [ ] Require press-and-hold for 1.5 seconds before SOS dispatch in the widget.
- [ ] Include latest location and route progress when available.
- [ ] Update marker state to emergency on received unresolved SOS.
- [ ] Leader can acknowledge and either leader or originating rider can resolve according to existing backend rules.
- [ ] Regroup remains a request; it does not change canonical route.
- [ ] Commit.

### Task 8: Wire left-behind warnings into group UI

**Files:**
- Create: `lib/features/realtime/presentation/rider_drawer.dart`
- Modify: `lib/features/navigation/presentation/live_navigation_screen.dart`
- Test: `test/safety/rider_drawer_test.dart`

- [ ] Show rider list with leader, distance-behind, off-route, delayed, stale, and SOS states.
- [ ] Private early warning appears only on the affected rider's device.
- [ ] Leader warning includes rider name and current route gap.
- [ ] Automatic detection never emits `regroup` or `sos` events.
- [ ] Run widget tests and commit.

### Task 9: Stage-3 multi-device verification

**Files:**
- Create: `docs/testing/stage-3-realtime-safety-checklist.md`

- [ ] One Android + one iPhone: verify marker movement during navigation.
- [ ] Stop network on one rider: verify delayed then stale state while navigation continues locally.
- [ ] Restore network: verify state refreshes before broadcasting resumes.
- [ ] Simulate/road-test route gap beyond threshold long enough to trigger leader warning.
- [ ] Verify Regroup reaches all connected members.
- [ ] Verify SOS marker/event reaches all connected members and resolves correctly.
- [ ] Confirm `last_locations` contains one row per active member, not GPS history.
- [ ] Confirm ending ride clears `last_locations` and stops broadcasts.
- [ ] Run automated tests and commit verification record.

## Stage 3 Exit Criteria

A private ride has smooth live rider markers, reconnection/staleness behavior, route-aware left-behind warnings, Regroup, and SOS, with no permanent high-frequency GPS history and no live data exposure to non-members.
