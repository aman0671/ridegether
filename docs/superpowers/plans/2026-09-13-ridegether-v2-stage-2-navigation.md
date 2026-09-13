# RideGether V2 Stage 2 — Embedded Navigation, Late Join, and Route Rejoin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the live-screen placeholder with Google turn-by-turn navigation using the leader-selected canonical route, including direct navigation for active late joiners and explicit rejoin behavior when a rider leaves the canonical route.

**Architecture:** Keep all Google Navigation plugin types inside an infrastructure adapter. Product logic works with RideGether-owned `CanonicalRoute`, `NavigationLocation`, `NavigationStatus`, and `RouteProgress` types. The navigation host waits for the first road-snapped location before loading route-token destinations, then emits normalized location/progress events for later realtime work.

**Tech Stack:** Flutter, `google_navigation_flutter ^0.11.0`, `permission_handler ^13.0.2`, existing Supabase ride state, canonical route token/polyline from Stage 1.

**Spec:** `docs/superpowers/specs/2026-09-13-ridegether-v2-design.md`

## Global Constraints

- Google Navigation Flutter stays behind `NavigationService` and Google-specific host files.
- The canonical route remains authoritative until leader changes it.
- Active late joiners skip waiting room.
- Route setup waits for first usable road-snapped location.
- Off-route riders are guided back to a forward canonical-route rejoin point, not an independent fastest route to final destination.
- The leader going off-route does not redefine the group route.

---

## File Structure Locked by This Stage

```text
lib/features/navigation/
  domain/navigation_location.dart
  domain/navigation_status.dart
  domain/route_progress.dart
  application/navigation_service.dart
  application/route_geometry.dart
  application/rejoin_planner.dart
  infrastructure/google_navigation_service.dart
  infrastructure/google_navigation_host.dart
  presentation/live_navigation_screen.dart
  presentation/group_controls_bar.dart

test/navigation/
  route_geometry_test.dart
  rejoin_planner_test.dart
  navigation_session_controller_test.dart
```


### Task 0: Add runtime location permission handling

**Files:**
- Modify: `pubspec.yaml`
- Create: `lib/features/navigation/application/location_permission_service.dart`
- Modify: `android/app/src/main/AndroidManifest.xml`
- Modify: `ios/Runner/Info.plist`
- Test: `test/navigation/location_permission_service_test.dart`

**Interfaces:**
- Produces `Future<LocationPermissionResult> ensureNavigationPermission()` with `granted`, `denied`, and `permanentlyDenied` outcomes.

- [ ] Add `permission_handler: ^13.0.2` and run `flutter pub get`.
- [ ] Add Android fine/coarse/background permissions required by the chosen background behavior and iOS `NSLocationWhenInUseUsageDescription` plus `NSLocationAlwaysAndWhenInUseUsageDescription` with RideGether-specific copy.
- [ ] Write a fake-adapter test proving `ensureNavigationPermission()` first requests foreground location and only requests background/always permission after foreground permission succeeds.
- [ ] Implement the adapter with `permission_handler`; on permanent denial, return `permanentlyDenied` so UI can offer app-settings guidance instead of repeatedly prompting.
- [ ] Run `flutter test test/navigation/location_permission_service_test.dart` and commit.

### Task 1: Define navigation-owned domain interfaces

**Files:**
- Create all `domain/*` files above
- Create: `lib/features/navigation/application/navigation_service.dart`
- Test: `test/navigation/navigation_service_contract_test.dart`

**Interfaces:**
- Produces:

```dart
abstract interface class NavigationService {
  Stream<NavigationLocation> get snappedLocations;
  Stream<NavigationStatus> get status;
  Future<void> initialize();
  Future<void> loadCanonicalRoute(CanonicalRoute route);
  Future<void> startGuidance();
  Future<void> stopGuidance();
  Future<void> loadRejoinRoute({required RoutePoint rejoinPoint, required CanonicalRoute canonicalRoute});
  Future<void> dispose();
}
```

- [ ] Write contract tests with a fake implementation proving product code can initialize, wait for location, load route, start, stop, and dispose without importing Google plugin types.
- [ ] Implement only the interface/domain types needed to pass tests.
- [ ] Run `flutter test test/navigation/navigation_service_contract_test.dart` and commit.

### Task 2: Implement canonical-route geometry projection

**Files:**
- Create: `lib/features/navigation/application/route_geometry.dart`
- Test: `test/navigation/route_geometry_test.dart`

**Interfaces:**
- Produces:

```dart
RouteProjection projectOntoRoute({
  required NavigationLocation location,
  required List<RoutePoint> polyline,
});
```

`RouteProjection` contains `progressM`, `distanceFromRouteM`, and `nearestSegmentIndex`.

- [ ] Write tests for straight route, curved polyline, point near segment boundary, and point clearly off route.
- [ ] Implement haversine segment lengths plus nearest-point projection in a local tangent approximation; accumulate segment distance to produce `progressM`.
- [ ] Accept a projection only when computed values are finite and progress is within `[0,totalRouteLength]`.
- [ ] Run tests and commit.

### Task 3: Implement forward rejoin-point selection

**Files:**
- Create: `lib/features/navigation/application/rejoin_planner.dart`
- Test: `test/navigation/rejoin_planner_test.dart`

**Interfaces:**
- Produces:

```dart
RoutePoint chooseForwardRejoinPoint({
  required RouteProjection lastGoodProjection,
  required NavigationLocation currentLocation,
  required List<RoutePoint> canonicalPolyline,
  double minimumForwardM = 250,
  double targetForwardM = 500,
});
```

- [ ] Write tests proving the rejoin point never goes behind `lastGoodProjection.progressM`, prefers roughly 500 m ahead, and clamps to destination near route end.
- [ ] Implement by walking forward through canonical segments until accumulated forward distance reaches target.
- [ ] Run tests and commit.

### Task 4: Implement Google Navigation adapter and view host

**Files:**
- Create: `lib/features/navigation/infrastructure/google_navigation_service.dart`
- Create: `lib/features/navigation/infrastructure/google_navigation_host.dart`
- Test: `test/navigation/navigation_session_controller_test.dart`

**Interfaces:**
- Consumes `CanonicalRoute` and emits RideGether-owned navigation types.
- Google plugin classes must not appear outside `infrastructure/`.

- [ ] Initialize terms and navigation session with `TaskRemovedBehavior.continueService` on Android.
- [ ] Subscribe to road-snapped location updates and expose them through `snappedLocations`.
- [ ] Do not call `setDestinations` until at least one road-snapped update has arrived.
- [ ] Load canonical route with `Destinations`, destination waypoint, and `RouteTokenOptions(routeToken: route.routeToken, travelMode: NavigationTravelMode.driving)`.
- [ ] Treat any `NavigationRouteStatus` other than `statusOk` as a normalized product error; map `locationUnavailable` to `Waiting for your location…`.
- [ ] Enable built-in navigation UI and use map ID `AppConfig.googleMapId` when constructing `GoogleMapsNavigationView`.
- [ ] Start guidance only after the route is accepted.
- [ ] Clean up listeners and call `GoogleMapsNavigator.cleanup()` on session end.
- [ ] Commit after tests pass.

### Task 5: Build live navigation screen and active late-join startup

**Files:**
- Create: `lib/features/navigation/presentation/live_navigation_screen.dart`
- Create: `lib/features/navigation/presentation/group_controls_bar.dart`
- Modify: `lib/core/navigation/app_router.dart`
- Modify: `lib/features/rides/application/ride_session_controller.dart`
- Test: `test/navigation/active_late_join_test.dart`

**Interfaces:**
- `/ride/:rideId/live` receives current state and active canonical route.

- [ ] Write test: active late join obtains state, waits for first navigation location, loads canonical route, then marks navigation ready.
- [ ] Render the navigation host full-screen with compact bottom controls (`Riders`, `Regroup`, `SOS`) but leave actions inert until Stage 3.
- [ ] Keep the live screen usable while the session is acquiring location by showing `Waiting for your location…` overlay rather than exiting.
- [ ] Ensure waiting-room members transition to the same screen when leader starts.
- [ ] Run tests and commit.

### Task 6: Detect off-route state and invoke rejoin navigation

**Files:**
- Modify: `lib/features/navigation/presentation/live_navigation_screen.dart`
- Create: `lib/features/navigation/application/navigation_session_controller.dart`
- Test: `test/navigation/off_route_rejoin_test.dart`

**Interfaces:**
- Produces normalized states `onRoute`, `offRoute`, `rejoining`, `arrived`.

- [ ] Write tests requiring deviation to persist for multiple location samples before entering `offRoute`.
- [ ] Use `route_geometry.dart` distance-from-route output with an initial 60 m deviation threshold and 3 consecutive samples; keep threshold isolated as configuration for road tuning.
- [ ] On confirmed deviation, compute a forward rejoin point and call `loadRejoinRoute`.
- [ ] After projection returns within threshold for 3 samples and progress is not behind the last canonical progress, reload the canonical route token and return to `onRoute`.
- [ ] Do not change `rides.active_route_version` from rider-side off-route handling.
- [ ] Run tests and commit.

### Task 7: Stage-2 cross-platform device verification

**Files:**
- Create: `docs/testing/stage-2-navigation-checklist.md`

- [ ] Verify leader-selected route starts turn-by-turn guidance on Android.
- [ ] Verify same ride starts turn-by-turn guidance on iPhone.
- [ ] Verify an active late joiner skips waiting room and starts the canonical route after first valid location.
- [ ] Use Navigation SDK simulation or a safe road test to intentionally miss a turn and verify UI shows `Off route, rejoining` before returning to the canonical route.
- [ ] Verify leader missing a turn is also guided back instead of redefining route.
- [ ] Run `flutter analyze && flutter test` and commit the checklist.

## Stage 2 Exit Criteria

Both platforms can run embedded turn-by-turn navigation from the leader-selected route, late joiners enter navigation directly, and a rider who deviates is guided to a forward rejoin point before continuing on the canonical route.
