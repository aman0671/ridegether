# RideGether Pre-Play Release Readiness Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Complete the six approved phone and Android Auto readiness improvements, validate them on two Android phones, and leave a concrete gate for the separate Play Store publication project.

**Architecture:** Keep the existing ride, navigation, alert, visual-theme, and Android Auto boundaries. Add focused adapters for navigation-audio preference storage and GPS health, and extend the existing Edge Function Places contract with an optional current-location bias. The Waiting Room continues to use authoritative ride membership and displays names without collecting location there. Each task begins with a failing test, ends with focused verification, and has its own commit.

**Tech Stack:** Flutter/Dart, `go_router`, `geolocator`, `shared_preferences` 2.5.5, Google Navigation SDK for Android 7.9.0, Supabase Edge Functions/Deno, PowerShell Android build script.

**Spec:** `docs/superpowers/specs/2026-09-22-pre-play-release-readiness-design.md`

## Global Constraints

- Preserve the approved visual theme and do not change map styling or rider-marker colors/sizes.
- The opening experience has no visible skip instruction; any touch on the full screen completes it exactly once.
- Only the leader may return to route selection, only while the ride is in `waiting`, and active navigation never exposes this action.
- The Waiting Room shows every rider's display name only; it does not request, publish, or calculate rider location, distance, or ETA.
- Muting affects Google navigation voice prompts only; quick-message sounds and the unacknowledged SOS alarm remain audible.
- GPS loss is recoverable and must not end the ride, stop live sharing, dismiss alerts, or create a second navigation session.
- Places autocomplete uses a 50,000 metre soft bias around the current device position when available; it never applies a fixed country/region restriction.
- Do not hardcode Google or Supabase secrets. The backend continues to read `GOOGLE_WEB_SERVICES_API_KEY` from Supabase secrets.
- Use test-driven development and preserve the existing passing test baseline.
- Build release APKs with `ridegether_v2/scripts/build-android.ps1 -Mode release`.
- Play Store publication is a separate project after all acceptance checks and live backend deployment pass.

## Review Focus

1. Returning from Route Choice without confirmation must preserve the existing route, while changing Car/Motorcycle mode keeps the existing incompatible-route clearing behavior.
2. A current-location bias result that completes after Create Ride is disposed must not update the widget or affect a later screen.
3. Partial, non-finite, or out-of-range autocomplete bias coordinates must be rejected without weakening session-token behavior.
4. Rapid phone/Android Auto mute toggles and navigation-session recreation must converge on one persisted desired state.
5. GPS loss during an SOS must leave the urgent alarm and acknowledgement flow operating normally.

---

### Task 1: Full-surface opening skip

**Files:**
- Modify: `ridegether_v2/lib/features/opening/presentation/opening_experience.dart`
- Test: `ridegether_v2/test/opening/opening_experience_test.dart`

**Interfaces:**
- Consumes: the existing idempotent `_complete()` transition.
- Produces: a full-screen tappable surface keyed `opening-surface`; no new public API.

- [ ] **Step 1: Write failing widget tests**

Add tests that tap `find.byKey(const Key('opening-surface'))` during the loading frame, video playback, and static fallback, then assert that the Home screen appears. Invoke both tap and simulated video completion in one test and assert navigation occurs once. Preserve a natural-completion test. Assert that neither `Tap to skip` nor any other skip instruction is rendered.

- [ ] **Step 2: Run the focused test and confirm failure**

Run: `flutter test test/opening/opening_experience_test.dart`

Expected: FAIL because `opening-surface` does not exist and a screen tap does not complete the experience.

- [ ] **Step 3: Implement the full-screen gesture**

Wrap the complete opening stack in:

```dart
GestureDetector(
  key: const ValueKey('opening-surface'),
  behavior: HitTestBehavior.opaque,
  onTap: _complete,
  child: Semantics(
    button: true,
    label: 'Continue to RideGether',
    child: openingContent,
  ),
)
```

Keep `_complete()` as the single idempotent exit path for tap, video completion, initialization failure, and timeout. Do not add visible copy.

- [ ] **Step 4: Verify the opening behavior**

Run: `flutter test test/opening/opening_experience_test.dart`

Expected: PASS, including the duplicate-completion and absent-copy cases.

- [ ] **Step 5: Commit**

```bash
git add ridegether_v2/lib/features/opening/presentation/opening_experience.dart ridegether_v2/test/opening/opening_experience_test.dart
git commit -m "feat: allow the opening video to be skipped"
```

### Task 2: Waiting Room names, route, and join-code controls

**Files:**
- Modify: `ridegether_v2/lib/features/rides/presentation/waiting_room_screen.dart`
- Modify: `ridegether_v2/lib/features/rides/presentation/route_choice_screen.dart`
- Modify: `ridegether_v2/test/rides/live_ui_test.dart`
- Modify: `ridegether_v2/test/rides/ride_flow_widget_test.dart`

**Interfaces:**
- Consumes: `RideSessionController.state`, `Ride.isWaiting`, `RideMember.isLeader`, `GoRouter`, and Flutter `Clipboard`.
- Produces: `chooseAnotherRouteButton` and `copyJoinCodeButton` widget keys.

- [ ] **Step 1: Write failing control-visibility tests**

Add widget cases proving every ride member's display name is rendered once, with no distance/ETA secondary text, and:

```dart
expect(find.byKey(const Key('chooseAnotherRouteButton')), findsOneWidget);
expect(find.byKey(const Key('copyJoinCodeButton')), findsOneWidget);
```

for a waiting leader. Assert the route button is absent for a member and absent once status is `active`. Tap the leader button in the `ride-1` fixture and expect `/ride/ride-1/routes`. When an active route already exists, assert Route Choice renders `returnToWaitingRoomButton`; tap it and expect `/ride/ride-1/waiting` with the same active-route version. Assert this button is absent during first-time route selection. Retain the existing mode-change behavior that clears an incompatible selection.

- [ ] **Step 2: Write the failing clipboard tests**

Install a `SystemChannels.platform` mock handler for `Clipboard.setData`, tap `copyJoinCodeButton`, and assert the exact join code is sent and `Join code copied` is shown. Add a handler that throws `PlatformException` and assert `Could not copy ride code` is shown without leaving the Waiting Room.

- [ ] **Step 3: Run the focused tests and confirm failure**

Run: `flutter test test/rides/live_ui_test.dart test/rides/ride_flow_widget_test.dart`

Expected: FAIL because the keyed actions and routing behavior are absent.

- [ ] **Step 4: Add the controls**

Render an explicit copy icon/action next to the code for every rider. Show the route action only when:

```dart
final isLeader = state.members.any(
  (member) => member.id == state.myMemberId && member.isLeader,
);
final canChooseAnotherRoute = ride.isWaiting && isLeader;
```

Use `context.go('/ride/${ride.id}/routes')`. On Route Choice, render an explicit leading return action only when `sessionController.state.activeRoute != null`, and route it back with `context.go('/ride/${ride.id}/waiting')` without calling `setTravelMode` or `selectRoute`. Handle clipboard failure locally and keep the Waiting Room mounted.

- [ ] **Step 5: Verify Waiting Room controls**

Run: `flutter test test/rides/live_ui_test.dart test/rides/ride_flow_widget_test.dart`

Expected: PASS for leader/member visibility, waiting/active status, navigation, exact copy, and failure handling.

- [ ] **Step 6: Commit**

```bash
git add ridegether_v2/lib/features/rides/presentation/waiting_room_screen.dart ridegether_v2/lib/features/rides/presentation/route_choice_screen.dart ridegether_v2/test/rides/live_ui_test.dart ridegether_v2/test/rides/ride_flow_widget_test.dart
git commit -m "feat: add Waiting Room route and code actions"
```

### Task 3: Current-location-biased Places autocomplete

**Files:**
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/handler.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/route_helpers.ts`
- Test: `ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts`
- Test: `ridegether_v2/supabase/functions/ride-api-v2/route_helpers_test.ts`
- Modify: `ridegether_v2/lib/features/rides/data/ride_api.dart`
- Modify: `ridegether_v2/lib/features/rides/presentation/create_ride_screen.dart`
- Modify: `ridegether_v2/test/rides/ride_api_test.dart`
- Modify: `ridegether_v2/test/rides/live_ui_test.dart`

**Interfaces:**
- Consumes: `CurrentLocationProvider` and existing Places autocomplete.
- Produces: `searchPlaces(String input, String sessionToken, {double? biasLatitude, double? biasLongitude})`; Edge dependency `searchPlaces(input, sessionToken, bias?)` where `bias` is a validated `PlaceSearchBias`.

- [ ] **Step 1: Write failing backend request-body tests**

First scan the current [Supabase breaking-change changelog](https://supabase.com/changelog?types=breaking-change) and confirm the existing Edge Function runtime needs no migration. Then test exact Google Places bodies for both cases. With valid coordinates, require:

```json
{
  "input": "MG Road",
  "sessionToken": "session-1",
  "locationBias": {
    "circle": {
      "center": {"latitude": 12.9716, "longitude": 77.5946},
      "radius": 50000
    }
  }
}
```

Without bias, assert `locationBias` is absent. Also assert `includedRegionCodes` and `locationRestriction` are absent in both cases.

- [ ] **Step 2: Write failing Edge contract validation tests**

Test that latitude/longitude are optional as a pair; one missing value, non-numeric or non-finite values, latitude outside `[-90, 90]`, and longitude outside `[-180, 180]` all return a validation error. Prove valid coordinates reach `deps.searchPlaces` unchanged. Prove the autocomplete session token is forwarded unchanged and the existing Place Details request still uses the token that completed that session.

- [ ] **Step 3: Run backend tests and confirm failure**

Run from `ridegether_v2`:

```powershell
deno test supabase/functions/ride-api-v2/route_helpers_test.ts supabase/functions/ride-api-v2/ride_api_contract_test.ts
```

Expected: FAIL because bias is not part of either signature or request body.

- [ ] **Step 4: Implement the optional soft bias**

Add:

```ts
export type PlaceSearchBias = {
  latitude: number;
  longitude: number;
};
```

When bias exists, add a 50,000-metre `locationBias.circle`. Do not add a country code or location restriction. Extend `handlePlaceSearch` validation and its dependency invocation.

- [ ] **Step 5: Write failing Dart API and Create screen tests**

Prove `RideApi.searchPlaces` sends `latitude` and `longitude` only when a bias exists. In widget tests, use a fake current-location provider and assert:

- the Create screen begins a best-effort location lookup without blocking text entry;
- suggestions requested after success include the bias;
- suggestions still work after permission denial, service-off, timeout, or lookup error and omit bias;
- tapping the existing current-location origin action refreshes the same bias used by later destination searches;
- a late location result after screen disposal is ignored.

- [ ] **Step 6: Run Flutter tests and confirm failure**

Run from `ridegether_v2`:

```powershell
flutter test test/rides/ride_api_test.dart test/rides/live_ui_test.dart
```

Expected: FAIL because the Dart contract and Create-screen bias state are absent.

- [ ] **Step 7: Implement Dart bias capture and serialization**

Use the named API values directly:

```dart
Future<List<PlaceSuggestion>> searchPlaces(
  String input,
  String sessionToken, {
  double? biasLatitude,
  double? biasLongitude,
});
```

Start the best-effort lookup in `initState` without awaiting it. Store only a valid mounted result. Pass both stored coordinate values to both origin and destination autocomplete fields. Catch location failures locally and continue with both values absent.

- [ ] **Step 8: Verify both sides and format**

Run from `ridegether_v2`:

```powershell
deno fmt supabase/functions/ride-api-v2
deno test supabase/functions/ride-api-v2/route_helpers_test.ts supabase/functions/ride-api-v2/ride_api_contract_test.ts
dart format --output=none --set-exit-if-changed lib test
flutter test test/rides/ride_api_test.dart test/rides/live_ui_test.dart
```

Expected: all commands PASS and no fixed-region field appears in the outgoing Places request.

- [ ] **Step 9: Commit**

```bash
git add ridegether_v2/supabase/functions/ride-api-v2 ridegether_v2/lib/features/rides ridegether_v2/test/rides
git commit -m "feat: bias place suggestions to the rider location"
```

### Task 4: Persistent navigation-mute synchronization

**Files:**
- Create: `ridegether_v2/lib/features/navigation/application/navigation_audio_preference_store.dart`
- Create: `ridegether_v2/test/navigation/navigation_audio_preference_store_test.dart`
- Modify: `ridegether_v2/pubspec.yaml`
- Modify: `ridegether_v2/lib/features/navigation/application/navigation_session_controller.dart`
- Modify: `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart`
- Modify: `ridegether_v2/test/navigation/navigation_session_controller_test.dart`
- Modify: `ridegether_v2/test/navigation/live_navigation_screen_test.dart`
- Modify: `ridegether_v2/test/ride_alerts/phone_ride_alert_integration_test.dart`
- Modify: `ridegether_v2/test/ride_alerts/android_auto_ride_projection_test.dart`

**Interfaces:**
- Consumes: native navigation controller audio API and `AndroidAutoRideProjection.setNavigationAudioMuted`.
- Produces: `NavigationAudioPreferenceStore.readMuted()` / `writeMuted(bool)` using key `navigationAudioMuted`; controller-owned `desiredAudioMuted` applied after every guidance start.

- [ ] **Step 1: Promote the existing preference package**

Add the already locked version as a direct dependency:

```yaml
dependencies:
  shared_preferences: 2.5.5
```

Run `flutter pub get` and verify `pubspec.lock` does not downgrade or introduce an unexpected version.

- [ ] **Step 2: Write failing preference-store tests**

Use `SharedPreferences.setMockInitialValues`. Assert missing key reads `false`, stored `true` reads `true`, and both values round-trip under exactly `navigationAudioMuted`. In the screen test, hold the preference read incomplete and assert the phone and Android Auto mute controls do not accept a toggle until loading finishes.

- [ ] **Step 3: Write failing controller synchronization tests**

Cover initial guidance, initialization retry, background/resume, rejoin, canonical-route replacement, and a recreated native controller. In every guidance-start path, assert the sequence includes `startGuidance()` followed by applying the current desired mute value. Add a rapid-toggle test in which the first native future completes after the second; the final native, projected, persisted, and UI state must all equal the last requested value. Add an SDK-failure case proving visible and stored state remain unchanged, and a storage-failure case proving the current native/UI value remains applied with a nonblocking restart warning.

- [ ] **Step 4: Write failing phone/Android Auto separation tests**

Assert a phone toggle and an Android Auto toggle call the same serialized method. Verify muting navigation does not suppress the quick-message notification path and does not silence or acknowledge SOS. Preserve the offline SOS acknowledgement behavior.

- [ ] **Step 5: Run focused tests and confirm failure**

Run from `ridegether_v2`:

```powershell
flutter test test/navigation/navigation_audio_preference_store_test.dart test/navigation/navigation_session_controller_test.dart test/navigation/live_navigation_screen_test.dart test/ride_alerts/phone_ride_alert_integration_test.dart test/ride_alerts/android_auto_ride_projection_test.dart
```

Expected: FAIL because state is screen-local, non-persistent, and not reapplied for every session path.

- [ ] **Step 6: Implement the store and controller-owned desired state**

Use a small interface with a production `SharedPreferences` implementation. Load it before starting guidance. Move desired mute ownership into `NavigationSessionController`; after every successful `startGuidance`, call the native audio setter with `desiredAudioMuted`, including `false`, so reused SDK state cannot disagree with the UI.

- [ ] **Step 7: Serialize toggle requests**

Route phone and car-surface events through one queued operation. For each requested value:

1. apply it to the current native session;
2. update the Android Auto projection;
3. update the mounted phone UI;
4. persist it.

If the native SDK setter fails, leave UI, projection, and stored state unchanged and show a retryable error. If persistence fails after native success, keep the current session/UI value and show a nonblocking message that the setting may reset after restart; a future app start falls back to the last stored value. Guard every async UI update with `mounted`.

- [ ] **Step 8: Verify mute reliability**

Run the same focused test command from Step 5, then:

```powershell
flutter analyze
```

Expected: all focused tests PASS; analyzer reports no issues.

- [ ] **Step 9: Commit**

```bash
git add ridegether_v2/pubspec.yaml ridegether_v2/pubspec.lock ridegether_v2/lib/features/navigation ridegether_v2/test/navigation ridegether_v2/test/ride_alerts
git commit -m "fix: keep navigation mute state synchronized"
```

### Task 5: Navigation GPS health and recovery UI

**Files:**
- Create: `ridegether_v2/lib/features/navigation/domain/navigation_gps_health.dart`
- Modify: `ridegether_v2/lib/features/navigation/infrastructure/google_navigation_service.dart`
- Modify: `ridegether_v2/lib/features/navigation/application/navigation_session_controller.dart`
- Modify: `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart`
- Modify: `ridegether_v2/test/navigation/navigation_session_controller_test.dart`
- Modify: `ridegether_v2/test/navigation/live_navigation_screen_test.dart`
- Modify: `ridegether_v2/test/ride_alerts/phone_ride_alert_integration_test.dart`

**Interfaces:**
- Consumes: Google Navigation Flutter plugin `setOnGpsAvailabilityChangeListener`, valid snapped-location updates, device location-service status, and the current navigation session.
- Produces: `enum NavigationGpsHealth { unknown, available, lost }`, optional `NavigationGpsHealthSource`, and a nonblocking recovery banner.

- [ ] **Step 1: Write failing controller state tests**

Use a fake optional GPS source. Assert `isGpsLost` maps to `lost`, `isGpsValidForNavigation` maps to `available`, and a valid snapped location also promotes `unknown` or `lost` to `available`. Duplicate/flapping events must not recreate guidance, enter `needsRetry`, or publish duplicate state notifications. Assert listener-registration failure records a diagnostic while guidance remains active.

- [ ] **Step 2: Write failing recovery-banner tests**

Assert:

- the initial no-fix state shows `Searching for GPS…`;
- a lost signal during active navigation shows a persistent nonmodal banner and keeps map/navigation controls mounted;
- if device location services are off, the banner exposes an `Open location settings` action through an injected settings launcher;
- a recovered event dismisses the banner automatically;
- a GPS event completing after disposal produces no exception.

- [ ] **Step 3: Add the SOS regression test**

Start an incoming SOS alarm, inject GPS loss and recovery, and assert the alarm remains active until local acknowledgement. Assert quick-message sound handling is likewise unchanged.

- [ ] **Step 4: Run focused tests and confirm failure**

Run from `ridegether_v2`:

```powershell
flutter test test/navigation/navigation_session_controller_test.dart test/navigation/live_navigation_screen_test.dart test/ride_alerts/phone_ride_alert_integration_test.dart
```

Expected: FAIL because GPS health has no app state or banner.

- [ ] **Step 5: Implement the optional Google GPS adapter**

Keep the base navigation-service interface compatible with test doubles by adding an optional capability interface:

```dart
abstract interface class NavigationGpsHealthSource {
  Stream<NavigationGpsHealth> get gpsHealth;
}
```

In the Google implementation, register one SDK listener per native session, translate plugin events defensively, and close/cancel it during disposal. Catch registration failure, record it through the existing diagnostic path, and continue guidance with `unknown` health so Google's built-in GPS treatment remains available. Do not create a replacement navigation session on `lost`.

- [ ] **Step 6: Add controller recovery behavior**

Expose GPS health as observable controller state. Keep route, live sharing, alerts, and guidance active on loss. Treat a valid snapped location as recovery even if the SDK does not emit a separate availability callback. Preserve existing terminal handling only for actual navigation initialization/guidance failures.

- [ ] **Step 7: Add the nonblocking UI and settings action**

Render the approved searching/lost copy above navigation controls without obscuring SOS. Query whether the device location service is enabled; show `Open location settings` only when it is off. Use an injected launcher in tests and the platform location-settings call in production.

- [ ] **Step 8: Verify recovery and alerts**

Run the Step 4 command and then:

```powershell
flutter analyze
```

Expected: tests PASS, SOS remains independent, and analyzer reports no issues.

- [ ] **Step 9: Commit**

```bash
git add ridegether_v2/lib/features/navigation ridegether_v2/test/navigation ridegether_v2/test/ride_alerts
git commit -m "feat: surface navigation GPS loss and recovery"
```

### Task 6: Full regression, device evidence, and Play-project gate

**Files:**
- Create: `docs/pre-play-release-test-checklist.md`
- Modify: `docs/next-steps.md`
- Modify only if a regression requires it: files owned by Tasks 1-5.

**Interfaces:**
- Consumes: all six completed product improvements and the existing two-phone/Android Auto test procedures.
- Produces: repeatable release-readiness evidence and a bounded input list for the separate Play Store project.

- [ ] **Step 1: Write the acceptance checklist before the final run**

Create a table with columns `Area`, `Scenario`, `Phone A`, `Phone B`, `Android Auto`, `Result`, and `Evidence`. Include every automated and manual acceptance item from Sections 10 and 11 of the design spec. Mark tablet visual review as deferred, not passed.

- [ ] **Step 2: Run all static and automated checks**

From `ridegether_v2`, run:

```powershell
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
deno fmt --check supabase/functions/ride-api-v2
deno test supabase/functions/ride-api-v2
git diff --check
Push-Location android
./gradlew.bat testDebugUnitTest lintRelease
Pop-Location
```

Expected: formatting clean, analyzer clean, every Flutter/Deno/native unit test PASS. Record exact test totals and tool versions in the checklist.

- [ ] **Step 3: Build the diagnostic release APK**

From `ridegether_v2`, run:

```powershell
./scripts/build-android.ps1 -Mode release
Get-FileHash build/app/outputs/flutter-apk/app-release.apk -Algorithm SHA256
```

Expected: release APK exists and its SHA-256 is recorded. This APK is for device validation; Play publication later uses a signed Android App Bundle.

- [ ] **Step 4: Review and deploy the backend delta**

Before deployment, inspect the Edge Function diff for secrets, input-validation regressions, and API-key placement. Scan the current [Supabase breaking-change changelog](https://supabase.com/changelog?types=breaking-change) and discover the installed CLI syntax rather than guessing:

```powershell
npx supabase functions deploy --help
```

Use the already linked/authenticated project workflow:

```powershell
npx supabase functions deploy ride-api-v2
```

Deploy only `ride-api-v2`; do not pass `--no-verify-jwt`. If the workspace is not linked, the installed CLI lacks the listed command, or credentials are missing, record the exact blocker and stop live autocomplete-bias validation; do not substitute a different project and do not paste secrets into commands or documentation. The command follows the current [Edge Function deployment guide](https://supabase.com/docs/guides/functions/deploy), but local `--help` output remains authoritative at execution time.

- [ ] **Step 5: Run the two-phone acceptance matrix**

On a newly installed build, record evidence for:

1. tap the opening video at the initial scene and during playback; each opens Home once, with no skip instruction;
2. create a Car ride, join from the second phone, and verify every rider name appears with no distance/ETA;
3. verify the leader can choose another route in Waiting Room, the member cannot, and neither can after navigation starts;
4. copy the code from both devices and paste it to prove the exact value;
5. create a Motorcycle ride and prove route selection and Start Ride use Motorcycle mode;
6. search with short origin/destination prefixes near the user and verify nearby results are ranked without excluding legitimate distant results;
7. mute on the phone, restart navigation/rejoin, and verify voice stays muted while a quick message remains audible and SOS remains urgent until acknowledged;
8. toggle mute from Android Auto and verify the phone and car surface converge;
9. disable device location, verify the GPS banner/settings action without ride loss, restore location, and verify automatic recovery;
10. trigger SOS during GPS loss and verify acknowledgement behavior is unchanged.

- [ ] **Step 6: Fix only evidenced regressions and rerun their owning checks**

For each failed checklist row, capture the exact screen/action and logs, add a failing test to the owning task's suite, make the smallest fix, rerun that focused suite, and repeat the full automated commands from Step 2 after all focused fixes pass.

- [ ] **Step 7: Update the roadmap for the separate Play project**

In `docs/next-steps.md`, mark only verified items complete. Add the remaining Play entry gates explicitly:

- closed-app/background SOS delivery and notification-policy design;
- private upload keystore and non-debug release signing;
- Play App Signing setup and registration of Play certificate SHA-1/SHA-256 fingerprints on the restricted Android Google key;
- target API 36 verification, version code/name decision, and signed AAB build;
- privacy policy, data-safety form, permissions declarations, store listing, screenshots, content rating, target audience, and app-access instructions;
- internal testing track upload and Play pre-launch report review;
- production rollout only after the Play draft and internal test are reviewed.

- [ ] **Step 8: Commit the verified release-readiness record**

```bash
git add docs/pre-play-release-test-checklist.md docs/next-steps.md
git commit -m "docs: record pre-Play release validation"
```

- [ ] **Step 9: Request whole-branch code review**

Review the complete range from `b5b7921` through the final validation commit against the approved design spec. Require the reviewer to inspect route-preservation behavior, member-name rendering, lifecycle disposal, autocomplete-bias validation and privacy, audio-toggle serialization, GPS/SOS independence, and all recorded test evidence. Resolve every material finding with a failing regression test and a separate fix commit before calling the branch ready for the Play project.

