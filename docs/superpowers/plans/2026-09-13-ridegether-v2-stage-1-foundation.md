# RideGether V2 Stage 1 — Mobile Foundation and Canonical Route Selection Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Produce a working Android/iOS Flutter app that anonymously authenticates, creates or joins rides, lets the leader search origin/destination, chooses one Google route alternative, stores it as the canonical route, and reaches the waiting room with the current Supabase backend.

**Architecture:** Build a thin Flutter client over the existing authenticated `ride-api` Edge Function, while keeping Google web-service calls server-side. Add versioned canonical-route storage in Postgres and a small app service layer so later navigation/realtime work does not couple UI directly to Supabase or Google SDK types.

**Tech Stack:** Flutter 3.44+, Dart 3.12+, `google_navigation_flutter ^0.11.0`, `supabase_flutter ^2.17.2`, `go_router ^18.0.1`, Supabase Postgres/Edge Functions, Google Places API (New), Google Routes API.

**Spec:** `docs/superpowers/specs/2026-09-13-ridegether-v2-design.md`

## Global Constraints

- Android minimum: API 24.
- iOS minimum: 16.0.
- Google Navigation Flutter remains isolated behind RideGether-owned navigation abstractions.
- Anonymous Supabase auth remains the no-signup entry path.
- Service-role and Google web-service secrets never ship in the app.
- The leader selects one canonical route before ride start.
- Joining remains allowed for both `waiting` and `active` rides.
- No permanent GPS history is introduced.
- Existing browser MVP remains untouched during this stage.

---

## File Structure Locked by This Stage

```text
ridegether_v2/
  pubspec.yaml
  lib/
    main.dart
    app.dart
    config/app_config.dart
    core/api/api_failure.dart
    core/navigation/app_router.dart
    features/auth/auth_bootstrap.dart
    features/rides/domain/ride.dart
    features/rides/domain/ride_member.dart
    features/rides/domain/canonical_route.dart
    features/rides/domain/route_candidate.dart
    features/rides/data/ride_api.dart
    features/rides/application/ride_session_controller.dart
    features/rides/presentation/home_screen.dart
    features/rides/presentation/create_ride_screen.dart
    features/rides/presentation/join_ride_screen.dart
    features/rides/presentation/route_choice_screen.dart
    features/rides/presentation/waiting_room_screen.dart
  test/
    auth/auth_bootstrap_test.dart
    rides/ride_api_test.dart
    rides/ride_session_controller_test.dart
    rides/late_join_routing_test.dart
  supabase/
    migrations/20260913_ride_routes.sql
    functions/ride-api/index.ts
    functions/ride-api/route_helpers.ts
```

### Task 1: Scaffold the Flutter app and pin platform baselines

**Files:**
- Create: `pubspec.yaml`
- Create: `lib/main.dart`
- Create: `lib/app.dart`
- Create: `lib/config/app_config.dart`
- Modify: `android/app/build.gradle.kts`
- Modify: `android/app/src/main/AndroidManifest.xml`
- Modify: `ios/Podfile`
- Modify: `ios/Runner/Info.plist`
- Modify: `ios/Runner/AppDelegate.swift`
- Test: `test/app_smoke_test.dart`

**Interfaces:**
- Produces: `AppConfig(supabaseUrl, supabasePublishableKey, googleMapId)` and a bootable `RideGetherApp`.
- Consumes: existing Supabase URL and publishable key only; no secret keys.

- [ ] **Step 1: Create the app with the final package identifiers**

Run:

```bash
flutter create --org app.ridegether --project-name ridegether_v2 ridegether_v2
cd ridegether_v2
```

Use Android application ID `app.ridegether.mobile` and iOS bundle ID `app.ridegether.mobile`.

- [ ] **Step 2: Add pinned dependencies**

Set `pubspec.yaml` dependencies to include:

```yaml
dependencies:
  flutter:
    sdk: flutter
  cupertino_icons: ^1.0.8
  google_navigation_flutter: ^0.11.0
  go_router: ^18.0.1
  supabase_flutter: ^2.17.2

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0
```

Run:

```bash
flutter pub get
```

Expected: dependency resolution succeeds without another Google Maps Flutter package.

- [ ] **Step 3: Set Android and iOS minimums**

In `android/app/build.gradle.kts`:

```kotlin
android {
    defaultConfig {
        minSdk = 24
    }
}
```

In `ios/Podfile`:

```ruby
platform :ios, '16.0'
```

Add `location` to `UIBackgroundModes` in `ios/Runner/Info.plist`.

- [ ] **Step 4: Create app configuration that reads only public build values**

Create `lib/config/app_config.dart`:

```dart
class AppConfig {
  const AppConfig({
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.googleMapId,
  });

  final String supabaseUrl;
  final String supabasePublishableKey;
  final String googleMapId;

  factory AppConfig.fromEnvironment() => const AppConfig(
        supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
        supabasePublishableKey: String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
        googleMapId: String.fromEnvironment('GOOGLE_MAP_ID'),
      );

  void validate() {
    if (supabaseUrl.isEmpty || supabasePublishableKey.isEmpty || googleMapId.isEmpty) {
      throw StateError('Missing required public app configuration.');
    }
  }
}
```

- [ ] **Step 5: Write the smoke test first**

Create `test/app_smoke_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/app.dart';

void main() {
  testWidgets('renders RideGether home shell', (tester) async {
    await tester.pumpWidget(const RideGetherApp());
    expect(find.text('RideGether'), findsOneWidget);
  });
}
```

Run:

```bash
flutter test test/app_smoke_test.dart
```

Expected: FAIL because `RideGetherApp` is not implemented yet.

- [ ] **Step 6: Implement the minimal shell and re-run the test**

Create `lib/app.dart` with a `MaterialApp` whose home contains the text `RideGether`, then run:

```bash
flutter test test/app_smoke_test.dart
```

Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add .
git commit -m "feat: scaffold RideGether Flutter app"
```

### Task 2: Bootstrap Supabase anonymous authentication

**Files:**
- Create: `lib/features/auth/auth_bootstrap.dart`
- Modify: `lib/main.dart`
- Test: `test/auth/auth_bootstrap_test.dart`

**Interfaces:**
- Produces: `Future<String> ensureAuthenticatedUserId()` returning the authenticated Supabase user UUID.
- Consumes: `Supabase.instance.client`.

- [ ] **Step 1: Write the failing auth bootstrap test using a small injectable contract**

Create `lib/features/auth/auth_bootstrap.dart` with only these declarations first:

```dart
abstract interface class AuthClient {
  String? get currentUserId;
  Future<String> signInAnonymously();
}

class AuthBootstrap {
  AuthBootstrap(this._client);
  final AuthClient _client;

  Future<String> ensureAuthenticatedUserId() => throw UnimplementedError();
}
```

Create `test/auth/auth_bootstrap_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/auth/auth_bootstrap.dart';

class FakeAuthClient implements AuthClient {
  FakeAuthClient({this.currentUserId, this.createdId = 'new-user'});
  @override
  String? currentUserId;
  final String createdId;
  int signInCalls = 0;

  @override
  Future<String> signInAnonymously() async {
    signInCalls++;
    currentUserId = createdId;
    return createdId;
  }
}

void main() {
  test('reuses an existing session', () async {
    final fake = FakeAuthClient(currentUserId: 'existing-user');
    final id = await AuthBootstrap(fake).ensureAuthenticatedUserId();
    expect(id, 'existing-user');
    expect(fake.signInCalls, 0);
  });

  test('creates an anonymous session when none exists', () async {
    final fake = FakeAuthClient();
    final id = await AuthBootstrap(fake).ensureAuthenticatedUserId();
    expect(id, 'new-user');
    expect(fake.signInCalls, 1);
  });
}
```

Run:

```bash
flutter test test/auth/auth_bootstrap_test.dart
```

Expected: FAIL because the method is unimplemented.

- [ ] **Step 2: Implement the bootstrap logic**

```dart
Future<String> ensureAuthenticatedUserId() async {
  final existing = _client.currentUserId;
  if (existing != null) return existing;
  return _client.signInAnonymously();
}
```

Run the same test; expected PASS.

- [ ] **Step 3: Initialize Supabase in `main.dart`**

Use:

```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = AppConfig.fromEnvironment()..validate();
  await Supabase.initialize(
    url: config.supabaseUrl,
    anonKey: config.supabasePublishableKey,
  );
  runApp(const RideGetherApp());
}
```

Create a concrete `SupabaseAuthClient` adapter whose `signInAnonymously()` calls `Supabase.instance.client.auth.signInAnonymously()` and returns `response.user!.id`.

- [ ] **Step 4: Commit**

```bash
git add lib test
git commit -m "feat: bootstrap anonymous Supabase sessions"
```

### Task 3: Add canonical-route schema without weakening current table security

**Files:**
- Create: `supabase/migrations/20260913_ride_routes.sql`

**Interfaces:**
- Produces: `ride_routes`, `rides.active_route_version`, route-progress/navigation-state columns.
- Consumes: current `rides`, `ride_members`, `last_locations`, `ride_events` tables.

- [ ] **Step 1: Save this migration exactly**

```sql
create table if not exists public.ride_routes (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  version integer not null check (version > 0),
  route_token text not null,
  encoded_polyline text not null,
  distance_m integer not null check (distance_m > 0),
  duration_s integer not null check (duration_s > 0),
  origin_place_id text,
  origin_name text not null,
  origin_lat double precision not null,
  origin_lng double precision not null,
  destination_place_id text,
  destination_name text not null,
  destination_lat double precision not null,
  destination_lng double precision not null,
  travel_mode text not null default 'DRIVE' check (travel_mode in ('DRIVE','TWO_WHEELER')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique (ride_id, version)
);

alter table public.ride_routes enable row level security;

alter table public.rides
  add column if not exists travel_mode text not null default 'DRIVE'
    check (travel_mode in ('DRIVE','TWO_WHEELER')),
  add column if not exists active_route_version integer;

alter table public.ride_members
  add column if not exists route_progress_m double precision,
  add column if not exists navigation_state text,
  add column if not exists route_version integer;

alter table public.last_locations
  add column if not exists route_progress_m double precision,
  add column if not exists navigation_state text,
  add column if not exists route_version integer;

alter table public.ride_events
  add column if not exists route_progress_m double precision;

create index if not exists ride_routes_ride_version_idx
  on public.ride_routes (ride_id, version desc);
```

- [ ] **Step 2: Apply the migration**

Run through the Supabase migration mechanism used by the project. Verify with:

```sql
select table_name, column_name
from information_schema.columns
where table_schema = 'public'
  and table_name in ('ride_routes','rides','ride_members','last_locations','ride_events')
order by table_name, ordinal_position;
```

Expected: all fields above exist; `ride_routes` has RLS enabled.

- [ ] **Step 3: Commit**

```bash
git add supabase/migrations/20260913_ride_routes.sql
git commit -m "feat: add versioned canonical ride routes"
```

### Task 4: Extend the Edge Function with Places and Routes helpers

**Files:**
- Create: `supabase/functions/ride-api/route_helpers.ts`
- Copy/Modify: `supabase/functions/ride-api/index.ts`
- Test: `supabase/functions/ride-api/route_helpers_test.ts`

**Interfaces:**
- Produces:
  - `searchPlaces(input: string, sessionToken: string): Promise<PlaceSuggestion[]>`
  - `getPlace(placeId: string, sessionToken: string): Promise<PlaceDetails>`
  - `computeRouteCandidates(origin: PlaceDetails, destination: PlaceDetails, travelMode: 'DRIVE'|'TWO_WHEELER'): Promise<RouteCandidate[]>`
- Consumes: Supabase secret `GOOGLE_WEB_SERVICES_API_KEY` restricted to Places API (New) and Routes API.

- [ ] **Step 1: Write pure parsing tests first**

Test duration conversion and route response parsing, including `1234s -> 1234` and rejection of routes with missing token/polyline.

- [ ] **Step 2: Implement typed helpers**

Define:

```ts
export type PlaceDetails = {
  placeId: string;
  name: string;
  lat: number;
  lng: number;
};

export type RouteCandidate = {
  routeToken: string;
  encodedPolyline: string;
  distanceM: number;
  durationS: number;
};
```

`computeRouteCandidates` must call `https://routes.googleapis.com/directions/v2:computeRoutes` with:

```json
{
  "origin": {"placeId": "..."},
  "destination": {"placeId": "..."},
  "travelMode": "DRIVE",
  "routingPreference": "TRAFFIC_AWARE",
  "computeAlternativeRoutes": true,
  "languageCode": "en-IN",
  "units": "METRIC"
}
```

Use field mask:

```text
routes.routeToken,routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline
```

Reject any candidate without `routeToken` or `encodedPolyline`.

- [ ] **Step 3: Keep the secret server-side**

Use:

```ts
const googleKey = Deno.env.get('GOOGLE_WEB_SERVICES_API_KEY');
if (!googleKey) throw new Error('GOOGLE_WEB_SERVICES_API_KEY is not configured');
```

Never return the key in any response or log line.

- [ ] **Step 4: Run helper tests**

```bash
deno test supabase/functions/ride-api/route_helpers_test.ts
```

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add supabase/functions/ride-api
git commit -m "feat: add server-side Google place and route helpers"
```

### Task 5: Add ride API actions for place search, route options, route selection, and active-route state

**Files:**
- Modify: `supabase/functions/ride-api/index.ts`
- Test: `supabase/functions/ride-api/ride_api_contract_test.ts`

**Interfaces:**
- Produces authenticated actions:
  - `place_search`
  - `place_details`
  - `route_options`
  - `select_route`
  - extended `state`
- Consumes: `ride_access`, `ride_routes`, existing leader/member authorization.

- [ ] **Step 1: Write contract tests for leader-only route selection**

Cover:
- member may request current `state`.
- only leader may call `route_options` and `select_route`.
- `select_route` inserts version 1 when none exists.
- later selections create `max(version)+1`.
- `state` returns `activeRoute` matching `rides.active_route_version`.

- [ ] **Step 2: Implement `route_options`**

Require leader ownership of `rideId`, load ride origin/destination place IDs, fetch place details if coordinates are absent, then return route candidates without inserting them.

- [ ] **Step 3: Implement `select_route` in a transaction-safe sequence**

Validate leader, compute next version, insert `ride_routes`, then update `rides.active_route_version` to that version. If the ride is already `active`, route replacement belongs to Stage 4; in Stage 1 reject with:

```json
{"error":"active_route_change_not_enabled"}
```

- [ ] **Step 4: Require a selected route before `start`**

Before changing status to `active`, verify `active_route_version is not null`; otherwise return:

```json
{"error":"route_required"}
```

- [ ] **Step 5: Extend `state` response**

Return:

```ts
{
  ride,
  activeRoute,
  members,
  locations,
  events,
  myMemberId
}
```

- [ ] **Step 6: Run Edge Function tests and deploy a new version**

Expected: all contract tests pass and `verify_jwt` remains enabled.

- [ ] **Step 7: Commit**

```bash
git add supabase/functions/ride-api
git commit -m "feat: support canonical route selection in ride api"
```

### Task 6: Build domain models and typed API adapter in Flutter

**Files:**
- Create: `lib/core/api/api_failure.dart`
- Create: `lib/features/rides/domain/ride.dart`
- Create: `lib/features/rides/domain/ride_member.dart`
- Create: `lib/features/rides/domain/canonical_route.dart`
- Create: `lib/features/rides/domain/route_candidate.dart`
- Create: `lib/features/rides/data/ride_api.dart`
- Test: `test/rides/ride_api_test.dart`

**Interfaces:**
- Produces `RideApi` methods:
  - `createRide(...)`
  - `previewRide(code)`
  - `joinRide(code, displayName)`
  - `getState(rideId)`
  - `searchPlaces(input, sessionToken)`
  - `getPlaceDetails(placeId, sessionToken)`
  - `getRouteOptions(rideId)`
  - `selectRoute(rideId, candidate)`
  - `startRide(rideId)`
- Consumes: Supabase Functions client.

- [ ] **Step 1: Write a failing error-mapping test**

Test that backend `ride_not_found` becomes `ApiFailure('This ride has ended or no longer exists.')` rather than exposing raw function errors.

- [ ] **Step 2: Define immutable domain models with `fromJson` factories**

`CanonicalRoute` must include route token, encoded polyline, distance, duration, origin/destination coordinates and route version.

- [ ] **Step 3: Implement one private invocation helper**

```dart
Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
  final response = await _client.functions.invoke('ride-api', body: body);
  final data = Map<String, dynamic>.from(response.data as Map);
  if (data['error'] != null) throw ApiFailure.fromBackendCode(data['error'] as String);
  return data;
}
```

Map all known backend codes used by the current function, including `ride_not_found`, `display_name_required`, `leader_only`, `not_a_member`, `route_required`, and `server_error`.

- [ ] **Step 4: Run tests**

```bash
flutter test test/rides/ride_api_test.dart
```

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/rides lib/core/api test/rides/ride_api_test.dart
git commit -m "feat: add typed ride api client"
```

### Task 7: Implement ride-session state machine including late-join routing decision

**Files:**
- Create: `lib/features/rides/application/ride_session_controller.dart`
- Test: `test/rides/ride_session_controller_test.dart`
- Test: `test/rides/late_join_routing_test.dart`

**Interfaces:**
- Produces `RideSessionController` with states `idle`, `loading`, `waitingRoom`, `activeRide`, `error`.
- Consumes: `RideApi`.

- [ ] **Step 1: Write failing state-transition tests**

Required assertions:
- joining a `waiting` ride -> `waitingRoom`.
- joining an `active` ride -> `activeRide`.
- joining an `ended`/not-found ride -> friendly `error`.
- leader start with route selected -> `activeRide`.

- [ ] **Step 2: Implement minimal controller transitions**

Keep navigation decisions as pure state; do not instantiate Google Navigation here.

- [ ] **Step 3: Run tests**

```bash
flutter test test/rides/ride_session_controller_test.dart test/rides/late_join_routing_test.dart
```

Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add lib/features/rides/application test/rides
git commit -m "feat: add ride session state machine"
```

### Task 8: Build Home, Create, Join, Route Choice, and Waiting Room screens

**Files:**
- Create: `lib/core/navigation/app_router.dart`
- Create: `lib/features/rides/presentation/home_screen.dart`
- Create: `lib/features/rides/presentation/create_ride_screen.dart`
- Create: `lib/features/rides/presentation/join_ride_screen.dart`
- Create: `lib/features/rides/presentation/route_choice_screen.dart`
- Create: `lib/features/rides/presentation/waiting_room_screen.dart`
- Modify: `lib/app.dart`
- Test: `test/rides/ride_flow_widget_test.dart`

**Interfaces:**
- Produces routes `/`, `/create`, `/join`, `/ride/:rideId/routes`, `/ride/:rideId/waiting`, `/ride/:rideId/live`.
- Consumes: `RideSessionController` and `RideApi`.

- [ ] **Step 1: Write a failing widget-flow test**

Assert Home shows `Create Ride` and `Join Ride`; a waiting ride routes to waiting room; an active join routes to `/live` without rendering the waiting-room title.

- [ ] **Step 2: Implement place autocomplete with a 300 ms debounce**

Use one random session token per create flow, call `place_search` only after at least 3 typed characters, then call `place_details` on selection.

- [ ] **Step 3: Implement route-choice cards**

Show each candidate's distance and duration. Use `GoogleMapsMapView` from `google_navigation_flutter` to draw the candidate polylines; do not add `google_maps_flutter`.

- [ ] **Step 4: Implement waiting-room controls**

Leader sees `Start Ride`; riders do not. Share code is visible. `Start Ride` calls backend and routes to `/live` only when successful.

- [ ] **Step 5: Run widget tests**

```bash
flutter test test/rides/ride_flow_widget_test.dart
```

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add lib test/rides/ride_flow_widget_test.dart
git commit -m "feat: add create join route selection and waiting room"
```

### Task 9: Configure mobile Google keys safely and run on both platforms

**Files:**
- Modify: `android/app/build.gradle.kts`
- Modify: `android/app/src/main/AndroidManifest.xml`
- Create: `secrets.properties.example`
- Modify: `.gitignore`
- Modify: `ios/Runner/AppDelegate.swift`
- Create: `ios/Flutter/Secrets.xcconfig.example`

**Interfaces:**
- Produces working native Google map/navigation SDK initialization on Android and iOS.
- Consumes separate app-restricted Android and iOS Google API keys.

- [ ] **Step 1: Enable required Google SDKs in the existing Cloud project**

Enable Navigation SDK for Android, Maps SDK for Android, Navigation SDK for iOS, and Maps SDK for iOS. Keep Routes API and Places API (New) enabled for the Edge Function web-service key.

- [ ] **Step 2: Create one Android-restricted key and one iOS-restricted key**

Android key restriction: package `app.ridegether.mobile` plus the debug/release SHA fingerprints; API restrictions limited to Navigation SDK and Maps SDK for Android.

The iOS key must use iOS application restriction `app.ridegether.mobile` and API restrictions limited to Navigation SDK and Maps SDK for iOS.

- [ ] **Step 3: Inject Android key using the Secrets Gradle Plugin**

Keep the real key in ignored `secrets.properties`. Manifest metadata must read `${MAPS_API_KEY}`.

- [ ] **Step 4: Inject iOS key from an ignored xcconfig and call `GMSServices.provideAPIKey`**

Do not hardcode the key in tracked Swift source.

- [ ] **Step 5: Run Android and iOS debug builds**

```bash
flutter devices
# Copy the Android device identifier printed above into DEVICE_ID, then run:
DEVICE_ID=the_device_identifier_from_flutter_devices
flutter run -d "$DEVICE_ID" --dart-define=SUPABASE_URL=https://gzwvfaopdrkhfjopblnu.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=SUPABASE_PUBLISHABLE_KEY --dart-define=GOOGLE_MAP_ID=9f79cd4c4982c43f69482527
```

Run the same build on iOS with the same public Dart defines.

Expected: both apps load the RideGether home screen and can render the route-choice map.

- [ ] **Step 6: Commit only templates/config plumbing**

```bash
git add .gitignore secrets.properties.example ios/Flutter/Secrets.xcconfig.example android ios
git commit -m "chore: configure mobile Google Maps credentials"
```

### Task 10: Stage-1 end-to-end verification

**Files:**
- Create: `docs/testing/stage-1-checklist.md`

**Interfaces:**
- Produces: a repeatable manual verification record for Android+iOS.

- [ ] **Step 1: Run all automated tests**

```bash
flutter analyze
flutter test
deno test supabase/functions/ride-api
```

Expected: no analyzer errors and all tests pass.

- [ ] **Step 2: Verify Android leader + iPhone rider**

Create a ride on Android, search places, select a route, confirm it, join the code from iPhone, and confirm both devices show the same waiting-room route summary.

- [ ] **Step 3: Verify late-join routing state without navigation implementation**

Start the ride on Android, join from iPhone after status is active, and verify the iPhone app routes directly to the `/live` placeholder instead of waiting room.

- [ ] **Step 4: Verify raw backend errors never appear**

Try an ended ride code and confirm the UI says `This ride has ended or no longer exists.`

- [ ] **Step 5: Commit the verification checklist**

```bash
git add docs/testing/stage-1-checklist.md
git commit -m "test: verify stage 1 cross-platform ride flow"
```

## Stage 1 Exit Criteria

Stage 1 is complete only when Android and iPhone can both anonymously authenticate, create/join the same ride, select/store one canonical route, render the same route summary, start the ride, and route an active late joiner directly to the live-screen placeholder. No live turn-by-turn guidance or realtime rider markers are required yet.
