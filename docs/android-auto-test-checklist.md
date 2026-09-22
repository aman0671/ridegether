# Android Auto + ride-alerts test checklist

Plan: `docs/superpowers/plans/2026-09-21-android-auto-ride-alerts.md`
Spec: `docs/superpowers/specs/2026-09-21-android-auto-ride-alerts-design.md`

This checklist covers Task 9 (final task) of the plan above. Tasks 1–8 (backend,
coordinator, native alert service, phone UI, Android Auto native surface,
messages/SOS/markers on the car) are implemented and committed; see
`.superpowers/sdd/2026-09-21-android-auto-ride-alerts/progress.md` and the
per-task reports in that same folder for full implementation detail.

## 1. Automated verification (completed)

All commands below were run against commit `391b4dd` on `feat/live-rider-markers`
in this environment on 2026-09-21, from `ridegether_v2/`.

| Check | Command | Result |
|---|---|---|
| Flutter analyzer | `flutter analyze` | Clean, no issues |
| Flutter tests | `flutter test` | 215/215 passed |
| Backend tests | `deno test supabase/functions/ride-api-v2 --allow-env` | 72/72 passed |
| Backend formatting | `deno fmt --check supabase/functions/ride-api-v2` | Clean (see note below) |
| Native unit tests | `gradlew :app:testDebugUnitTest` | 19/19 passed (5 alert-reducer + 7 nav-info-mapper + 7 car-app-service/preset/voice-validation) |
| Native release lint | `gradlew :app:lintRelease` | Clean, 0 errors (see note below) |
| Release build | `flutter build apk --release --target-platform android-arm64` | Produced `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (45.5 MB) |

**Two real, pre-existing issues were found and fixed while running this
verification** (neither was introduced by Tasks 1–8; both were pre-existing gaps
surfaced for the first time by actually running the full check):

- `deno fmt` found `supabase/functions/ride-api-v2/index.ts` used single-quoted
  strings and different line wrapping than the project's formatter style.
  Reformatted with `deno fmt`; all 72 backend tests still pass afterward.
- `gradlew :app:lintRelease` found 12 real `NewApi` errors: `RideAlertService.kt`
  (Task 5) called `NotificationChannel`/`NotificationManager.createNotificationChannel`
  unconditionally, but those APIs require API 26 while the app's `minSdk` is 24 —
  this would have crashed the ride-alert foreground service on real Android
  24/25 devices. Fixed by guarding `createChannels()` with
  `Build.VERSION.SDK_INT >= Build.VERSION_CODES.O`; below that level the
  channel is simply never created (notifications fall back to their
  `NotificationCompat.Builder` priority, which was already set). Also disabled
  the `PropertyEscape` lint check for the app module — the other 2 lint
  "errors" were Windows path-escaping warnings against
  `android/local.properties`, which is git-ignored, machine-generated, and
  never shipped, so there is nothing in the repository to fix.

All three fixed files (`android/app/build.gradle.kts`,
`.../alerts/RideAlertService.kt`, `supabase/functions/ride-api-v2/index.ts`)
were re-verified: tests still pass, lint is clean, formatting is clean.

**Not run in this environment and not automatable by an agent**: `flutter build`
was not followed by a Play Store upload; no `.aab` was produced (only the
plan's requested `.apk`); code signing still uses the debug keystore
(`signingConfig = signingConfigs.getByName("debug")` in
`android/app/build.gradle.kts`) — a private upload keystore and real release
signing config are required before any Play Console upload, per
`docs/next-steps.md`'s existing Step 3.

## 2. Supabase deployment (requires your action)

This environment has no Supabase CLI installed and no linked/authenticated
Supabase project — deploying requires your own project credentials. Please run:

1. **Apply the migration** (only the new one; earlier migrations should already
   be applied from prior stages):
   ```
   supabase db push --include-all=false
   ```
   or apply `supabase/migrations/20260921000000_sos_acknowledgements.sql`
   directly via the Supabase SQL editor. Verify:
   - `public.ride_event_acknowledgements` exists with primary key `(event_id, member_id)`.
   - Row-level security is **enabled** on the table.
   - The cascade-delete foreign keys to `ride_events(id)` and `ride_members(id)` exist.
   - The trigger/function that broadcasts a private ride-event update on insert exists and fires.
2. **Deploy the Edge Function** with JWT verification enabled:
   ```
   supabase functions deploy ride-api-v2 --no-verify-jwt=false
   ```
   Confirm the `GOOGLE_WEB_SERVICES_API_KEY` secret is still set for the function
   (do not print its value). Then smoke-test against a real test ride:
   - An authenticated `state` request succeeds for a ride member.
   - An unauthenticated or non-member request is rejected.
   - `acknowledge_event` succeeds for a real SOS event and is idempotent on retry.
   - `sos_route_summary` returns a route using the ride's active travel mode
     (motorcycle → `TWO_WHEELER`, car → `DRIVE`).
3. In Supabase Realtime settings, confirm **Allow public access** is off for the
   ride-events channel (carried over from the existing SOS/message delivery
   requirement in `docs/next-steps.md`).

## 3. Two-device phone-only validation (requires physical devices)

Install the same release APK on two Android phones/tablets and exercise, in
both directions where applicable:

- [ ] Ordinary group message, both directions; sender never chimes for their own message.
- [ ] Navigation mute/unmute is independent of message and SOS audio.
- [ ] One SOS: sender/leader resolution, receiver acknowledgement, distance/ETA shown, resolve stops the alarm for everyone.
- [ ] Two simultaneous SOS events: each rider's acknowledgement is independent; the alarm keeps sounding until all are acknowledged or resolved.
- [ ] Screen off / screen locked: SOS alarm and message chime still fire.
- [ ] Network loss during an active SOS, then reconnect: state resynchronizes without replaying already-acknowledged alerts.
- [ ] Acknowledge while offline: alarm stops locally immediately, shows "Acknowledged — waiting to sync", then syncs once back online.
- [ ] Kill and relaunch the app (process recreation) mid-ride: an unacknowledged SOS resumes alarming; an already-locally-acknowledged one stays silent.
- [ ] Stale or missing rider location: SOS shows an aged/"unavailable" label but Acknowledge remains available.
- [ ] Leave ride / end ride (leader): local ride-alert state and the foreground service both stop cleanly.

## 4. Android Auto DHU validation (requires the Desktop Head Unit + a phone)

Start the DHU, connect one phone with an active ride, and verify:

- [ ] The app is discoverable and connects (navigation category).
- [ ] Shared map/guidance, maneuver card, and ETA match the phone.
- [ ] All four action-strip actions appear in order: SOS, Message, Mute/Unmute, End navigation.
- [ ] Remote rider markers appear on the car map (compact photo/initials, no marker for the driver's own vehicle), with SOS emphasis on an active sender.
- [ ] Message → preset list → selecting a preset sends the message and returns to guidance.
- [ ] Message → Custom → the reply notification's dictation flow (no keyboard) delivers a transcribed message; blank or over-120-character dictation is silently rejected.
- [ ] SOS → confirmation screen → confirming creates the same SOS event as the phone flow (visible on both phone and car).
- [ ] Incoming SOS shows sender name, distance/ETA (or the explicit unavailable label), Acknowledge, and Show rider.
- [ ] Show rider moves the car's own camera to the rider at zoom 16 without altering the destination or route.
- [ ] Only one audio stream plays for any given alert (no doubling between phone and car).
- [ ] End navigation stops guidance and returns to a non-guiding map on the car **without** ending the ride on the phone.
- [ ] Disconnecting the car mid-alert leaves the phone's own alerts/audio completely unaffected; reconnecting shows current alerts again without replaying past audio.
- [ ] No crash across repeated connect/disconnect cycles.

## 5. Physical vehicle/head-unit distribution gate

Do not use a directly sideloaded APK to decide whether the navigation app is
discoverable on a real vehicle/head unit. Android's official testing guidance
requires real-vehicle apps to be installed from a trusted source such as Google
Play. Android Auto's **Allow unknown sources** developer option does not apply
to Android for Cars App Library apps. It can still expose messaging
notifications, which explains why a sideloaded RideGether build can show **“No
new messages during this drive”** without exposing its navigation template.

Official reference:
<https://developer.android.com/training/cars/testing#test-real-vehicles>

- [ ] Complete DHU discovery, service/session creation, map, and template checks
  before preparing a physical-display build.
- [ ] Configure an upload key and Play App Signing.
- [ ] Upload the test build through Play Internal App Sharing or an Internal Test
  Track; production rollout is not required.
- [ ] Add the Play-delivered build certificate SHA-1 to the Android-restricted
  Google Maps/Navigation API key.
- [ ] Install the build from the Play-generated link/account, then reconnect
  Android Auto and verify RideGether appears as a navigation app.
- [ ] Only if the trusted build fails, capture ADB logs for
  `RideGetherCarAppService`, `RideGetherCarSession`,
  `RideGetherNavigationScreen`, and AndroidX Car App host validation.

## 6. Release readiness notes

- **Android Auto navigation support in the Google Navigation SDK is a Preview
  capability.** The stable Android for Cars App Library (already vendored by
  the Flutter navigation plugin) is used; no alpha-only car UI components were
  added. Play submission must still go through Android Auto's own safety/quality
  review, which is separate from standard Play app review.
- **Foreground service declarations**: `RideAlertService` declares
  `foregroundServiceType="location|mediaPlayback"`; Play Console's Play Data
  safety / permissions declarations must list both foreground service types and
  their justification (ongoing ride-alert delivery and the SOS alarm/message
  chime) before submission.
- **Notification permission**: `POST_NOTIFICATIONS` (API 33+) is already
  declared; the runtime permission request/rationale flow should be validated
  on a real API 33+ device as part of the two-device pass above.
- **Hard platform limits that remain outside the app's control**: an explicit
  Android "Force stop" on the app prevents all background work (including the
  SOS alarm) until the user reopens RideGether; Android's Doom Not Disturb and
  battery-optimization settings can independently silence or defer
  notifications/alarms. Neither can be overridden by the app and both should be
  called out in end-user help content, not treated as bugs.
- **Signing**: release builds currently sign with the debug keystore
  (tracked in `docs/next-steps.md`'s existing Play-publishing step); a private
  upload keystore must be created before any real Play Console upload.
- **Actual device/DHU versions, and the outcomes of sections 2–5 above, should
  be recorded here once run** — this checklist intentionally has no results
  filled in for those sections because they require real Supabase credentials,
  physical devices, and the DHU, none of which are available in this
  environment.
