# Android Auto Ride Alerts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add Android Auto guidance plus reliable phone/car group-message sounds, per-rider offline SOS acknowledgement, and fastest-route SOS distance and ETA.

**Architecture:** Supabase remains authoritative for ride events, per-member acknowledgements, and route summaries. A Flutter `RideAlertCoordinator` interprets state and Realtime updates, while one native Android foreground service owns durable acknowledgement state, notifications, and audio for both the phone and Android Auto. A native `CarAppService` attaches a second map surface and driver-safe templates to the existing singleton Google Navigation session.

**Tech Stack:** Flutter 3.47.4 / Dart 3.13.3, Kotlin/JVM 17 source compiled with Android Studio JBR 25, Gradle 9.3.1, compileSdk 36, minSdk 24, Android for Cars App Library 1.7.0, Google Navigation SDK 7.9.0, Supabase Postgres/Realtime/Edge Functions, Deno.

**Spec:** `docs/superpowers/specs/2026-09-21-android-auto-ride-alerts-design.md`

## Global Constraints

- Keep package ID `app.ridegether.mobile` and namespace `app.ridegether.ridegether_v2`.
- Keep route creation, joining, profile editing, travel-mode selection, and route-alternative selection on the phone.
- Use the stable Android for Cars App Library 1.7.0 already supplied by the vendored navigation plugin; do not introduce alpha car components.
- Use one Navigation SDK navigator and one alert-audio owner per Android device.
- Navigation mute controls Google guidance only; it never mutes messages or SOS.
- A message plays one brief pleasant chime. SOS repeats until the local rider acknowledges it or the event is resolved.
- Offline acknowledgement stops local audio immediately and synchronizes later.
- Each rider acknowledges independently; only the sender or leader resolves globally.
- Calculate SOS distance with Google Routes `TRAFFIC_AWARE_OPTIMAL` using the ride's `DRIVE` or `TWO_WHEELER` mode. Never substitute straight-line distance.
- Keep `GOOGLE_WEB_SERVICES_API_KEY` in Supabase secrets and `MAPS_API_KEY` in the git-ignored Android secrets file.
- Respect hardware volume, Do Not Disturb, notification permission, and explicit force-stop.
- Run native Gradle commands with `JAVA_HOME=C:\Program Files\Android\Android Studio\jbr`; the machine-wide `JAVA_HOME` currently points to JDK 11.

## Review Focus

- Duplicate state refresh and Realtime delivery must produce exactly one message chime and one SOS activation; Task 4 tests event-ID/update-time deduplication.
- An acknowledgement made offline must remain silent after process recreation and later sync once; Tasks 4 and 5 test persisted pending acknowledgement recovery.
- Two simultaneous SOS events must keep the urgent sound active until both are locally acknowledged or resolved; Tasks 4 and 5 test the active-ID set.
- Missing or stale rider locations and failed Routes API calls must show an explicit unavailable/stale state without changing the group destination; Tasks 2 and 6 test these branches.
- Connecting or disconnecting Android Auto while an alert is active must not duplicate audio or discard state; Tasks 7 and 8 test lifecycle handoff.

---

### Task 1: Per-rider SOS acknowledgement storage and backend contract

**Files:**
- Create: `ridegether_v2/supabase/migrations/20260921000000_sos_acknowledgements.sql`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/handler.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts`

**Interfaces:**
- Consumes: existing `RideApiDeps`, `RideEventRecord`, `handleRideApiAction`, and private Realtime topic `ride:<rideId>:live`.
- Produces: `RideEventAcknowledgementRecord`, `listEventAcknowledgements(rideId)`, `upsertEventAcknowledgement(eventId, memberId, acknowledgedAt)`, and `acknowledge_event -> {event, acknowledgement}`.

- [ ] **Step 1: Add failing contract tests for independent and idempotent acknowledgement**

Add tests that assert a helper acknowledgement does not change the event status, a second rider creates a second record, a retry returns the first record, the sender cannot acknowledge their own SOS, and resolved events return their resolved event without inserting a record.

```ts
Deno.test("SOS acknowledgements are independent and idempotent", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "sender", "rider");
  const helperA = deps.seedMember(ride.id, "helper-a", "rider");
  const helperB = deps.seedMember(ride.id, "helper-b", "rider");
  const event = deps.seedEvent(ride.id, "sender", { type: "sos", status: "open" });

  const first = await handleRideApiAction(deps, { userId: "helper-a" }, {
    action: "acknowledge_event", rideId: ride.id, eventId: event.id,
    acknowledgedAt: "2026-09-21T03:00:00.000Z",
  });
  const retry = await handleRideApiAction(deps, { userId: "helper-a" }, {
    action: "acknowledge_event", rideId: ride.id, eventId: event.id,
    acknowledgedAt: "2026-09-21T03:00:05.000Z",
  });
  await handleRideApiAction(deps, { userId: "helper-b" }, {
    action: "acknowledge_event", rideId: ride.id, eventId: event.id,
    acknowledgedAt: "2026-09-21T03:01:00.000Z",
  });

  assertEquals((first.event as RideEventRecord).status, "open");
  assertEquals(retry.acknowledgement, first.acknowledgement);
  assertEquals(deps.acknowledgements.map((a) => a.memberId).sort(),
    [helperA.id, helperB.id].sort());
});
```

- [ ] **Step 2: Run the focused Deno test and verify RED**

Run: `deno test supabase/functions/ride-api-v2/ride_api_contract_test.ts --filter "acknowledgements are independent" --allow-env`

Expected: FAIL because `FakeRideApiDeps.acknowledgements` and per-member storage do not exist and the current implementation changes the event to `acknowledged`.

- [ ] **Step 3: Add the additive migration**

Create the table, index, RLS boundary, and private Realtime broadcast trigger.

```sql
create table if not exists public.ride_event_acknowledgements (
  event_id uuid not null references public.ride_events(id) on delete cascade,
  member_id uuid not null references public.ride_members(id) on delete cascade,
  acknowledged_at timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (event_id, member_id)
);

alter table public.ride_event_acknowledgements enable row level security;

create index if not exists ride_event_acknowledgements_member_idx
  on public.ride_event_acknowledgements (member_id, acknowledged_at desc);

create or replace function private.broadcast_ride_event_acknowledgement()
returns trigger language plpgsql security definer set search_path = '' as $function$
declare event_ride_id uuid;
begin
  select ride_id into event_ride_id
  from public.ride_events where id = new.event_id;
  perform realtime.send(
    jsonb_build_object(
      'eventId', new.event_id,
      'rideId', event_ride_id,
      'memberId', new.member_id,
      'acknowledgedAt', new.acknowledged_at
    ),
    'ride_event_acknowledgement',
    'ride:' || event_ride_id || ':live',
    true
  );
  return new;
end;
$function$;

drop trigger if exists ride_event_acknowledgement_broadcast
  on public.ride_event_acknowledgements;
create trigger ride_event_acknowledgement_broadcast
after insert or update on public.ride_event_acknowledgements
for each row execute function private.broadcast_ride_event_acknowledgement();
```

- [ ] **Step 4: Replace global acknowledgement with per-member upsert**

Add this record and dependency shape, enrich `buildStatePayload` events with acknowledgement arrays, and keep legacy `open` and `acknowledged` events active until resolved.

```ts
export interface RideEventAcknowledgementRecord {
  eventId: string;
  memberId: string;
  acknowledgedAt: string;
}

listEventAcknowledgements(rideId: string):
  Promise<RideEventAcknowledgementRecord[]>;
upsertEventAcknowledgement(
  eventId: string,
  memberId: string,
  acknowledgedAt: string,
): Promise<RideEventAcknowledgementRecord>;
```

Validate `acknowledgedAt` as a parseable timestamp no more than 30 seconds in the future. Make the real Supabase adapter upsert on `event_id,member_id`; do not update `ride_events.status` during acknowledgement.

- [ ] **Step 5: Run backend tests and format**

Run:

```powershell
deno test supabase/functions/ride-api-v2/ride_api_contract_test.ts --allow-env
deno fmt --check supabase/functions/ride-api-v2/handler.ts supabase/functions/ride-api-v2/ride_api_contract_test.ts
```

Expected: all tests PASS and formatting is clean.

- [ ] **Step 6: Commit**

```powershell
git add ridegether_v2/supabase/migrations/20260921000000_sos_acknowledgements.sql ridegether_v2/supabase/functions/ride-api-v2/handler.ts ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts
git commit -m "feat: store per-rider SOS acknowledgements"
```

### Task 2: Fastest-route SOS distance and ETA

**Files:**
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/route_helpers.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/route_helpers_test.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/handler.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/index.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts`

**Interfaces:**
- Consumes: active ride membership, SOS event location, `last_locations`, ride `travelMode`, and `GOOGLE_WEB_SERVICES_API_KEY`.
- Produces: action `sos_route_summary` and `SosRouteSummary {eventId, distanceM, durationS, sosLocationRecordedAt, receiverLocationRecordedAt, calculatedAt}`.

- [ ] **Step 1: Write failing Routes helper tests**

```ts
Deno.test("computeFastestRouteSummary requests one traffic-aware route", async () => {
  let request: Record<string, unknown> = {};
  const fetchImpl = ((_input, init) => {
    request = JSON.parse(String(init?.body));
    return Promise.resolve(new Response(JSON.stringify({
      routes: [{ distanceMeters: 7400, duration: "720s" }],
    }), { status: 200 }));
  }) as typeof fetch;

  const result = await computeFastestRouteSummary(
    { lat: 12.9, lng: 77.5 }, { lat: 13.0, lng: 77.6 },
    "TWO_WHEELER", "key", fetchImpl,
  );
  assertEquals(request.routingPreference, "TRAFFIC_AWARE_OPTIMAL");
  assertEquals(request.computeAlternativeRoutes, false);
  assertEquals(result, { distanceM: 7400, durationS: 720 });
});
```

Also test an empty routes array, non-positive distance, invalid duration, and non-2xx response.

- [ ] **Step 2: Run the helper tests and verify RED**

Run: `deno test supabase/functions/ride-api-v2/route_helpers_test.ts --filter "FastestRoute"`

Expected: FAIL because the helper is absent.

- [ ] **Step 3: Implement the single-route helper**

```ts
export type LatLng = { lat: number; lng: number };
export type FastestRouteSummary = { distanceM: number; durationS: number };

export async function computeFastestRouteSummary(
  origin: LatLng,
  destination: LatLng,
  travelMode: TravelMode,
  apiKey: string,
  fetchImpl: FetchLike = fetch,
): Promise<FastestRouteSummary>;
```

Use the field mask `routes.distanceMeters,routes.duration`, coordinate waypoints, `TRAFFIC_AWARE_OPTIMAL`, `computeAlternativeRoutes: false`, `en-IN`, and metric units. Reject missing or invalid first-route fields.

- [ ] **Step 4: Write failing handler tests**

Cover authorized member success, unrelated-user rejection, non-SOS event rejection, resolved SOS rejection, fresh live destination preferred over captured event coordinates, captured fallback, missing destination, invalid receiver coordinates, and both travel modes.

```ts
const result = await handleRideApiAction(deps, { userId: "receiver" }, {
  action: "sos_route_summary",
  rideId: ride.id,
  eventId: sos.id,
  receiverLatitude: 12.90,
  receiverLongitude: 77.50,
  receiverRecordedAt: "2026-09-21T03:00:00.000Z",
});
assertEquals(result.routeSummary, {
  eventId: sos.id,
  distanceM: 7400,
  durationS: 720,
  sosLocationRecordedAt: "2026-09-21T03:00:05.000Z",
  receiverLocationRecordedAt: "2026-09-21T03:00:00.000Z",
  calculatedAt: deps.nowIso,
});
```

- [ ] **Step 5: Implement and dispatch `sos_route_summary`**

Validate membership before reading locations. Choose the SOS member's newest last-location row only when it is newer than the event snapshot; otherwise use the event snapshot. Add `sos_route_summary` to the API-key-required actions in `index.ts`.

- [ ] **Step 6: Run all Edge Function tests**

Run: `deno test supabase/functions/ride-api-v2 --allow-env`

Expected: all tests PASS.

- [ ] **Step 7: Commit**

```powershell
git add ridegether_v2/supabase/functions/ride-api-v2
git commit -m "feat: calculate fastest route to SOS riders"
```

### Task 3: Flutter acknowledgement and SOS route models

**Files:**
- Modify: `ridegether_v2/lib/features/ride_events/domain/ride_event.dart`
- Create: `ridegether_v2/lib/features/ride_events/domain/sos_route_summary.dart`
- Modify: `ridegether_v2/lib/features/rides/data/ride_api.dart`
- Modify: `ridegether_v2/lib/features/group_riding/data/realtime_ride_channel.dart`
- Modify: `ridegether_v2/test/ride_events/ride_event_test.dart`
- Modify: `ridegether_v2/test/rides/ride_api_test.dart`
- Modify: `ridegether_v2/test/group_riding/realtime_ride_channel_test.dart`

**Interfaces:**
- Consumes: Task 1 and Task 2 JSON payloads.
- Produces: `RideEventAcknowledgement`, `RideEvent.acknowledgements`, `RideEvent.isAcknowledgedBy(memberId)`, `SosRouteSummary`, `RideApi.getSosRouteSummary`, and a typed acknowledgement Realtime stream.

- [ ] **Step 1: Write failing parsing and transport tests**

```dart
test('parses per-rider acknowledgements and checks current member', () {
  final event = RideEvent.fromJson({...sosJson, 'acknowledgements': [
    {'memberId': 'member-a', 'acknowledgedAt': '2026-09-21T03:00:00Z'},
  ]});
  expect(event.isAcknowledgedBy('member-a'), isTrue);
  expect(event.isAcknowledgedBy('member-b'), isFalse);
});

test('requests fastest SOS route with receiver sample', () async {
  final summary = await api.getSosRouteSummary(
    rideId: 'ride-1', eventId: 'event-1',
    receiverLatitude: 12.9, receiverLongitude: 77.5,
    receiverRecordedAt: DateTime.utc(2026, 9, 21, 3),
  );
  expect(summary.distanceM, 7400);
  expect(client.lastBody['action'], 'sos_route_summary');
});
```

Test malformed acknowledgement timestamps, wrong ride acknowledgement broadcasts, legacy events with no acknowledgement array, and unavailable route responses.

- [ ] **Step 2: Run focused Flutter tests and verify RED**

Run: `flutter test test/ride_events/ride_event_test.dart test/rides/ride_api_test.dart test/group_riding/realtime_ride_channel_test.dart`

Expected: FAIL because the new models and stream are absent.

- [ ] **Step 3: Implement immutable models and API methods**

```dart
class RideEventAcknowledgement {
  const RideEventAcknowledgement({
    required this.eventId,
    required this.memberId,
    required this.acknowledgedAt,
  });
  final String eventId;
  final String memberId;
  final DateTime acknowledgedAt;
}

class SosRouteSummary {
  const SosRouteSummary({
    required this.eventId,
    required this.distanceM,
    required this.durationS,
    required this.sosLocationRecordedAt,
    required this.receiverLocationRecordedAt,
    required this.calculatedAt,
  });
  final String eventId;
  final int distanceM;
  final int durationS;
  final DateTime sosLocationRecordedAt;
  final DateTime receiverLocationRecordedAt;
  final DateTime calculatedAt;
}
```

Change `acknowledgeEvent` to return `({RideEvent event, RideEventAcknowledgement acknowledgement})`. Add `Stream<RideEventAcknowledgement> get acknowledgements` to `RealtimeRideChannel` and subscribe to `ride_event_acknowledgement` without mixing it into the location or event parsers.

- [ ] **Step 4: Run focused and full Flutter tests**

Run:

```powershell
flutter test test/ride_events test/rides/ride_api_test.dart test/group_riding/realtime_ride_channel_test.dart
flutter analyze
```

Expected: PASS and no analysis issues.

- [ ] **Step 5: Commit**

```powershell
git add ridegether_v2/lib/features/ride_events ridegether_v2/lib/features/rides/data/ride_api.dart ridegether_v2/lib/features/group_riding/data/realtime_ride_channel.dart ridegether_v2/test
git commit -m "feat: model SOS acknowledgements and route summaries"
```

### Task 4: Ride alert coordinator and offline state machine

**Files:**
- Create: `ridegether_v2/lib/features/ride_alerts/application/ride_alert_coordinator.dart`
- Create: `ridegether_v2/lib/features/ride_alerts/application/ride_alert_platform.dart`
- Create: `ridegether_v2/lib/features/ride_alerts/domain/pending_sos_acknowledgement.dart`
- Create: `ridegether_v2/test/ride_alerts/ride_alert_coordinator_test.dart`

**Interfaces:**
- Consumes: `RideApi`, current member ID, ride events, acknowledgement stream, latest receiver location, member display names, and an injected clock/timer scheduler.
- Produces: `RideAlertState`, platform commands, route-summary refreshes, offline acknowledgement synchronization, and Android Auto projection data.

- [ ] **Step 1: Write failing state-machine tests**

Cover one-shot messages, own-event suppression, duplicate state/Realtime delivery, two simultaneous SOS events, offline acknowledgement, retry success, process restoration, resolved-event stop, stale route cache, 100-metre/30-second refresh threshold, two-minute alert-open refresh, and route failure fallback.

```dart
test('two SOS alarms stop only after both are locally acknowledged', () async {
  final platform = FakeRideAlertPlatform();
  final coordinator = RideAlertCoordinator(
    rideId: 'ride-1', memberId: 'me', api: api,
    platform: platform, clock: clock,
  );
  await coordinator.mergeEvents([sos('a'), sos('b')]);
  expect(platform.activeSosIds, {'a', 'b'});
  await coordinator.acknowledge('a');
  expect(platform.activeSosIds, {'b'});
  await coordinator.acknowledge('b');
  expect(platform.activeSosIds, isEmpty);
});
```

- [ ] **Step 2: Run the coordinator test and verify RED**

Run: `flutter test test/ride_alerts/ride_alert_coordinator_test.dart`

Expected: FAIL because the feature does not exist.

- [ ] **Step 3: Define the platform boundary**

```dart
abstract interface class RideAlertPlatform {
  Stream<RideAlertAction> get actions;
  Future<void> startRide({required String rideId, required String memberId});
  Future<void> stopRide();
  Future<void> playMessage({required String eventId, required String sender, required String text});
  Future<void> activateSos(SosAlertPresentation alert);
  Future<void> updateSos(SosAlertPresentation alert);
  Future<void> acknowledgeSosLocally(PendingSosAcknowledgement acknowledgement);
  Future<void> resolveSos(String eventId);
  Future<List<PendingSosAcknowledgement>> pendingAcknowledgements();
}
```

`RideAlertAction` is a sealed hierarchy for acknowledge, show rider, select preset, submit voice text, toggle navigation audio, and end navigation. `SosAlertPresentation` contains event ID, sender member ID/name, location freshness, optional route distance/duration, and pending-sync state.

- [ ] **Step 4: Implement deterministic coordinator behavior**

Use maps keyed by event ID, compare `updatedAt`, and retain a handled-message ID set so authoritative refresh does not replay sounds. Persist before stopping SOS audio. Treat local pending acknowledgements as acknowledged even when the backend event remains open. Retry pending items serially after Realtime subscription and every authoritative refresh.

- [ ] **Step 5: Run focused tests**

Run: `flutter test test/ride_alerts/ride_alert_coordinator_test.dart`

Expected: all coordinator tests PASS.

- [ ] **Step 6: Commit**

```powershell
git add ridegether_v2/lib/features/ride_alerts ridegether_v2/test/ride_alerts
git commit -m "feat: coordinate ride alerts and offline SOS acknowledgements"
```

### Task 5: Native Android alert bridge, sounds, and foreground service

**Files:**
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertBridge.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertService.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertStore.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertActionReceiver.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertReducer.kt`
- Create: `ridegether_v2/tool/generate_alert_sounds.dart`
- Create: `ridegether_v2/android/app/src/main/res/raw/ride_message_chime.wav`
- Create: `ridegether_v2/android/app/src/main/res/raw/ride_sos_alarm.wav`
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/MainActivity.kt`
- Modify: `ridegether_v2/android/app/src/main/AndroidManifest.xml`
- Modify: `ridegether_v2/android/app/build.gradle.kts`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertReducerTest.kt`
- Create: `ridegether_v2/lib/features/ride_alerts/infrastructure/android_ride_alert_platform.dart`
- Create: `ridegether_v2/test/ride_alerts/android_ride_alert_platform_test.dart`

**Interfaces:**
- Consumes: Task 4 `RideAlertPlatform` calls through MethodChannel `app.ridegether.mobile/ride_alerts`.
- Produces: native persistent pending-ack store, one-shot chime, active-SOS set, one repeating player, notifications, and EventChannel `app.ridegether.mobile/ride_alert_actions`.

- [ ] **Step 1: Write failing reducer and Dart bridge tests**

```kotlin
@Test fun `alarm remains active until every SOS is acknowledged`() {
  val state = reduce(emptySet(), Activate("a"))
  val two = reduce(state, Activate("b"))
  assertEquals(setOf("a", "b"), two)
  assertEquals(setOf("b"), reduce(two, Acknowledge("a")))
}
```

The Dart test mocks both channels and proves every platform method uses the exact wire keys and parses queued actions safely.

- [ ] **Step 2: Run tests and verify RED**

Run:

```powershell
flutter test test/ride_alerts/android_ride_alert_platform_test.dart
$env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr'; cd android; .\gradlew.bat :app:testDebugUnitTest --tests "*RideAlertReducerTest"
```

Expected: FAIL because the bridge and reducer are absent.

- [ ] **Step 3: Generate and inspect original audio assets**

Implement a deterministic PCM WAV generator. The message asset is a 550 ms C6/E6/G6 bell envelope at low amplitude. The SOS asset is a 1.8 second alternating A5/E6 pulse pattern; the service inserts a 700 ms pause between loops. Run `dart run tool/generate_alert_sounds.dart`, verify both WAV headers and durations in a unit helper, and listen once on a development phone before acceptance.

- [ ] **Step 4: Implement durable native state and service commands**

Use SharedPreferences file `ride_alert_state` with keys `ride_id`, `member_id`, `active_sos_json`, and `pending_ack_json`. `acknowledgeSosLocally` must commit the pending record before reducing the active set and stopping audio.

```kotlin
sealed interface RideAlertCommand {
  data class Activate(val eventId: String) : RideAlertCommand
  data class Acknowledge(val eventId: String) : RideAlertCommand
  data class Resolve(val eventId: String) : RideAlertCommand
  data object StopRide : RideAlertCommand
}
```

Create notification channels `ride_messages` and `ride_sos`. Use `AudioAttributes.USAGE_NOTIFICATION` for the chime and `USAGE_ALARM` for SOS. Use one looping `MediaPlayer`; do not start audio for an already-active event ID. The ongoing notification exposes explicit immutable broadcast `PendingIntent`s for acknowledge and show-rider.

- [ ] **Step 5: Register modern Android permissions and service types**

Add `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, and `androidx.car.app.NAVIGATION_TEMPLATES`. Register `RideAlertService` as non-exported with `foregroundServiceType="location|mediaPlayback"` and the action receiver as non-exported. Start the service only while the activity is visible and the active ride begins.

- [ ] **Step 6: Implement MethodChannel/EventChannel bridge**

Register `RideAlertBridge` from `MainActivity.configureFlutterEngine`. Native notification actions write local state even without a Dart listener; queued actions are replayed once when Flutter subscribes.

- [ ] **Step 7: Run native, Dart, and manifest checks**

Run:

```powershell
flutter test test/ride_alerts
$env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr'; cd android; .\gradlew.bat :app:testDebugUnitTest :app:processDebugMainManifest
```

Expected: PASS with no manifest merge errors.

- [ ] **Step 8: Commit**

```powershell
git add ridegether_v2/android ridegether_v2/lib/features/ride_alerts ridegether_v2/test/ride_alerts ridegether_v2/tool/generate_alert_sounds.dart
git commit -m "feat: add reliable Android ride alert service"
```

### Task 6: Integrate alerts and route summaries into phone navigation

**Files:**
- Modify: `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart`
- Modify: `ridegether_v2/lib/features/rides/presentation/live_ride_session_screen.dart`
- Modify: `ridegether_v2/lib/features/ride_events/domain/ride_event.dart`
- Modify: `ridegether_v2/test/navigation/live_navigation_screen_test.dart`
- Create: `ridegether_v2/test/ride_alerts/phone_ride_alert_integration_test.dart`

**Interfaces:**
- Consumes: Tasks 3-5 coordinator/platform and existing latest progress sample, member list, event stream, acknowledgement stream, session refresh, navigation mute, and marker emphasis.
- Produces: phone banners/notifications with sender, route distance, ETA, freshness, pending-sync state, and lifecycle start/stop wiring.

- [ ] **Step 1: Write failing widget and integration tests**

Test that a normal remote message produces one chime, own message produces none, SOS shows sender and route summary, offline acknowledge stops locally and displays `Acknowledged — waiting to sync`, retry removes the pending label, missing route shows `Route distance unavailable`, and navigation mute does not issue any ride-alert mute command.

```dart
expect(find.text('SOS — Aman Kumar'), findsOneWidget);
expect(find.textContaining('7.4 km'), findsOneWidget);
expect(find.textContaining('12 min'), findsOneWidget);
await tester.tap(find.text('Acknowledge'));
await tester.pump();
expect(fakePlatform.activeSosIds, isEmpty);
expect(find.text('Acknowledged — waiting to sync'), findsOneWidget);
```

- [ ] **Step 2: Run the tests and verify RED**

Run: `flutter test test/ride_alerts/phone_ride_alert_integration_test.dart test/navigation/live_navigation_screen_test.dart`

Expected: new tests FAIL while existing tests remain green.

- [ ] **Step 3: Wire lifecycle and Realtime inputs**

Create the coordinator when the authoritative ride/member values are known. Start the platform after successful live-channel subscription. Feed initial events, event updates, acknowledgements, member names, and progress samples. On reconnect, refresh authoritative state before retrying pending acknowledgements. Dispose in the existing serialized group teardown before navigation cleanup.

- [ ] **Step 4: Replace direct event UI actions with coordinator actions**

Keep the existing two-second phone SOS hold and message sheet. Route acknowledgements through local persistence first. Render fastest-route distance as one decimal below 10 km and whole kilometres at or above 10 km; format ETA to nearest minute. Label cached results with calculation age and never show straight-line fallback.

- [ ] **Step 5: Run Flutter checks**

Run:

```powershell
flutter test test/ride_alerts test/navigation/live_navigation_screen_test.dart
flutter analyze
```

Expected: PASS and no analysis issues.

- [ ] **Step 6: Commit**

```powershell
git add ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart ridegether_v2/lib/features/rides/presentation/live_ride_session_screen.dart ridegether_v2/lib/features/ride_events ridegether_v2/test
git commit -m "feat: deliver phone message and SOS alerts"
```

### Task 7: Android Auto service and shared navigation surface

**Files:**
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarAppService.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarSession.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt`
- Create: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/AndroidAutoNavInfoMapper.kt`
- Create: `ridegether_v2/android/app/src/main/res/xml/automotive_app_desc.xml`
- Modify: `ridegether_v2/android/app/src/main/AndroidManifest.xml`
- Modify: `ridegether_v2/android/app/build.gradle.kts`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/AndroidAutoNavInfoMapperTest.kt`
- Create: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarAppServiceTest.kt`

**Interfaces:**
- Consumes: vendored `AndroidAutoBaseScreen`, `GoogleMapsNavigationNavUpdatesService.navInfoLiveData`, Navigation SDK singleton, and Task 5 native alert store/event bus.
- Produces: discoverable navigation-category `CarAppService`, map surface, maneuver/routing information, travel estimates, and four safe actions.

- [ ] **Step 1: Write failing native mapping/service tests**

Test empty/invalid NavInfo, current step mapping, distance units, remaining-time ETA, debug host validation, release sample allowlist, and template action count/order.

```kotlin
@Test fun `release service uses the built-in sample host allowlist`() {
  val validator = service.createHostValidatorFor(debuggable = false)
  assertFalse(validator === HostValidator.ALLOW_ALL_HOSTS_VALIDATOR)
}
```

- [ ] **Step 2: Run native tests and verify RED**

Run: `$env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr'; cd ridegether_v2/android; .\gradlew.bat :app:testDebugUnitTest --tests "*auto*"`

Expected: FAIL because the car components are absent.

- [ ] **Step 3: Add Android Auto discovery metadata**

`automotive_app_desc.xml` contains:

```xml
<?xml version="1.0" encoding="utf-8"?>
<automotiveApp>
    <uses name="template" />
    <uses name="notification" />
</automotiveApp>
```

Manifest additions include `ACCESS_SURFACE`, `NAVIGATION_TEMPLATES`, `com.google.android.gms.car.application`, `androidx.car.app.minCarApiLevel=2`, and an exported `CarAppService` with action `androidx.car.app.CarAppService` and category `androidx.car.app.category.NAVIGATION`.

- [ ] **Step 4: Implement host validation and session lifecycle**

```kotlin
override fun createHostValidator(): HostValidator =
  if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
    HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
  } else {
    HostValidator.Builder(applicationContext)
      .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
      .build()
  }
```

`onCreateSession` returns a session whose `onCreateScreen` returns `RideGetherNavigationScreen`.

- [ ] **Step 5: Implement the shared car map and guidance template**

Extend `AndroidAutoBaseScreen`, observe plugin `NavInfo` LiveData, map it into `RoutingInfo` and `TravelEstimate`, and call `invalidate()` on updates. Set the action strip in this order: SOS, Message, navigation audio, End navigation. Use only map controls in the map action strip. End navigation sends an action to Flutter to stop only local guidance; it never ends the group ride.

- [ ] **Step 6: Run native tests and manifest processing**

Run:

```powershell
$env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr'; cd ridegether_v2/android
.\gradlew.bat :app:testDebugUnitTest :app:processDebugMainManifest
```

Expected: PASS and merged manifest includes the car service once.

- [ ] **Step 7: Commit**

```powershell
git add ridegether_v2/android
git commit -m "feat: add Android Auto navigation surface"
```

### Task 8: Android Auto messages, SOS, distance, and rider markers

**Files:**
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt`
- Modify: `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/alerts/RideAlertBridge.kt`
- Create: `ridegether_v2/lib/features/ride_alerts/infrastructure/android_auto_ride_projection.dart`
- Modify: `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart`
- Modify: `ridegether_v2/lib/features/group_riding/presentation/google_group_overlay_controller.dart`
- Create: `ridegether_v2/test/ride_alerts/android_auto_ride_projection_test.dart`
- Modify: `ridegether_v2/test/group_riding/google_group_overlay_controller_test.dart`
- Modify: `ridegether_v2/android/app/src/test/kotlin/app/ridegether/ridegether_v2/auto/RideGetherCarAppServiceTest.kt`

**Interfaces:**
- Consumes: coordinator projection state, native alert event bus, `GoogleMapsAutoViewController`, existing compact marker renderer, and car screen actions.
- Produces: car preset list, voice custom message event, two-step SOS confirmation, in-context message alert, persistent SOS presentation, acknowledge/show-rider actions, and remote rider markers.

- [ ] **Step 1: Write failing projection and template tests**

Test marker exclusion for the current member, stable marker IDs, compact photo/initial icons, one message alert, SOS alert sender/distance/ETA, route-unavailable text, acknowledge action, show-rider focus, and no second audio command when the car attaches.

```dart
test('car attachment projects alerts without replaying audio', () async {
  await projection.attach();
  await coordinator.mergeEvents([sosEvent]);
  await projection.detach();
  await projection.attach();
  expect(platform.activateSosCalls, 1);
  expect(autoEvents.where((e) => e.name == 'showSos'), hasLength(2));
});
```

- [ ] **Step 2: Run focused tests and verify RED**

Run:

```powershell
flutter test test/ride_alerts/android_auto_ride_projection_test.dart test/group_riding/google_group_overlay_controller_test.dart
$env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr'; cd android; .\gradlew.bat :app:testDebugUnitTest --tests "*RideGetherCarAppServiceTest"
```

Expected: new tests FAIL.

- [ ] **Step 3: Implement bidirectional projection**

Use `GoogleMapsAutoViewController.listenForAutoScreenAvailabilityChangedEvents` to attach/detach projection. Send state through `sendCustomNavigationAutoEvent`; native actions return through the Task 5 EventChannel. Projection never owns audio and therefore cannot duplicate it.

- [ ] **Step 4: Implement driver-safe message and SOS flows**

Message opens a list limited to existing presets plus Custom. Custom triggers Android Auto voice reply; blank or over-120-character transcripts are rejected. SOS opens a confirmation template, then invokes the existing create-SOS flow. Incoming ordinary messages call `AppManager.showAlert` for 10 seconds. Incoming SOS uses an in-context alert plus the ongoing Task 5 notification; Acknowledge persists locally before notifying Flutter.

- [ ] **Step 5: Project remote markers and show-rider camera**

Reuse the compact marker bitmap bytes and stable member IDs on the auto map controller. Never add the current member marker. Apply SOS emphasis to the affected rider. Show rider animates the car map to zoom 16 without calling `setDestinations` or altering the group guidance route.

- [ ] **Step 6: Run Flutter and native tests**

Run:

```powershell
flutter test test/ride_alerts test/group_riding/google_group_overlay_controller_test.dart
$env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr'; cd android; .\gradlew.bat :app:testDebugUnitTest
```

Expected: PASS.

- [ ] **Step 7: Commit**

```powershell
git add ridegether_v2/android ridegether_v2/lib ridegether_v2/test
git commit -m "feat: add group alerts and riders to Android Auto"
```

### Task 9: Deploy, build, and two-device/DHU acceptance

**Files:**
- Modify: `docs/next-steps.md`
- Create: `docs/android-auto-test-checklist.md`

**Interfaces:**
- Consumes: all previous tasks, configured Supabase project, Android API key, two Android phones/tablets, and Android Auto Desktop Head Unit.
- Produces: deployed migration/function, release APK, recorded acceptance results, and a clear Play-review readiness status.

- [ ] **Step 1: Run complete automated verification**

```powershell
cd ridegether_v2
flutter analyze
flutter test
deno test supabase/functions/ride-api-v2 --allow-env
deno fmt --check supabase/functions/ride-api-v2
$env:JAVA_HOME='C:\Program Files\Android\Android Studio\jbr'
cd android
.\gradlew.bat :app:testDebugUnitTest :app:lintRelease
cd ..
flutter build apk --release --target-platform android-arm64
```

Expected: analysis clean, all Flutter/Deno/native tests pass, lint passes, and `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` is produced.

- [ ] **Step 2: Apply and verify the Supabase migration**

Use the configured Supabase deployment workflow to apply only `20260921000000_sos_acknowledgements.sql`. Verify the table, primary key, RLS enabled flag, trigger, and private Realtime broadcast function. Do not print secret values.

- [ ] **Step 3: Deploy and smoke-test `ride-api-v2`**

Deploy with JWT verification enabled. Confirm `GOOGLE_WEB_SERVICES_API_KEY` remains present. Invoke authenticated state, acknowledge, and SOS route summary requests for a test ride; verify unauthorized requests fail and route summaries use the active travel mode.

- [ ] **Step 4: Validate phone-only scenarios on two devices**

Install the same APK on both devices. Exercise ordinary messages in both directions, own-message suppression, navigation mute, one SOS, two simultaneous SOS events, each rider's independent acknowledgement, sender/leader resolution, screen off, network loss, offline acknowledgement, reconnect synchronization, process recreation, stale location, missing location, and ride leave/end cleanup.

- [ ] **Step 5: Validate Android Auto with DHU**

Start DHU, connect one phone, start a ride on the phone, and verify discovery, shared map/guidance, maneuver card, ETA, four actions, remote rider markers, preset message, voice message, SOS confirmation, sender/distance/ETA alert, acknowledge, show-rider focus, mute separation, one audio stream, phone fallback after disconnect, and no crash across reconnect.

- [ ] **Step 6: Record limitations and release readiness**

Document actual device/Android versions, DHU version, passed scenarios, any host-specific limitation, Navigation SDK Preview status, foreground-service declarations required in Play Console, Android Auto review requirement, and the explicit force-stop/Do Not Disturb limits.

- [ ] **Step 7: Final regression and commit**

Run `git diff --check` and `git status --short`, confirm no generated `.kotlin`, secrets, logs, or APKs are staged, then commit documentation.

```powershell
git add docs/next-steps.md docs/android-auto-test-checklist.md
git commit -m "docs: record Android Auto validation"
```
