# Android live build progress

Last verified: 2026-09-20

Branch: `feat/live-rider-markers`

Current test artifact: Android build 20

## Current functionality

- Live Supabase create/join/start/end ride flow with private ride channels.
- Google Places autocomplete, current-location origin, server-side Routes API,
  map-first alternative-route selection, and embedded turn-by-turn navigation.
- New rides default to Motorcycle routing. The leader can switch between
  Motorcycle and Car on the route map; changing mode clears the old selection
  and reloads however many alternatives Google returns for that mode.
- The selected route mode is stored with the ride and passed to Navigation SDK
  for canonical guidance and off-route rejoin guidance.
- Server-side route generation uses `TRAFFIC_AWARE_OPTIMAL`, the exhaustive
  live-traffic preference Google documents as equivalent to the Google Maps
  website and mobile app.
- Every rider sees the same non-blocking rules notice when guidance starts:
  "Routes may not reflect every restriction. Follow local signs and traffic
  rules."
- Other-rider markers with profile photos or initials. The current rider does
  not receive a duplicate custom marker.
- Rider marker bitmaps remain 96 x 122 pixels for detail and are registered at
  2x, producing a 48 x 61 logical-pixel map footprint. SOS emphasis stays
  inside the same footprint.
- An always-visible SOS control uses a real two-second press-and-hold. Active
  SOS events show the sender, available location, acknowledge/resolve actions,
  map focus, and red emphasis on that rider's marker.
- One Message action provides break and general presets plus custom messages up
  to 120 characters. Foreground riders receive an in-app banner, haptic cue,
  and an alert sound for SOS.
- Events persist in `ride_events`, arrive through the existing private
  Realtime channel, and are restored from authoritative ride-state polling.
- Cold app launch plays the approved six-second RideGether MP4. Reduced-motion
  mode or a video initialization failure shows the approved final logo frame,
  and Android launcher icons use the same artwork.

## Live backend

- Applied the additive `ride_events_v2` production migration from
  `ridegether_v2/supabase/migrations/20260919000000_ride_events.sql`. It
  preserves and backfills the existing legacy event rows.
- Deployed active `ride-api-v2` version 9 with JWT verification (function id
  `14d8172e-9d97-4d5f-a521-684b5e3cc62c`).
- Version 9 includes the leader-only `set_travel_mode` action for waiting rides
  and clears an earlier route selection before route alternatives are refreshed.
- The API enforces active membership, SOS idempotency, one unresolved SOS per
  member, message validation/rate limiting, and acknowledge/resolve permissions.
- The backend Google key remains only in the Supabase secret
  `GOOGLE_WEB_SERVICES_API_KEY`.
- The dashboard-only Supabase Realtime **Allow public access** setting still
  needs an authorized operator to confirm it is off before production rollout.

## Verification

- `flutter analyze`: no issues.
- `flutter test`: 154 tests passed.
- `deno test supabase/functions/ride-api-v2`: 51 tests passed, including 43
  `ride-api-v2` contract tests.
- `git diff --check`: clean.
- Build 16 passed a two-device smoke test on a Samsung Galaxy Tab S9 FE+
  (`SM-X610`, Android 15/API 35) and Xiaomi `23122PCD1I` (Android 15/API 35).
- Build 18 has automated verification and still needs the SOS, Message, map
  focus, and smaller-marker flows checked on both physical devices.
- Build 19's opening video and logo were confirmed working on the phone.
- Build 20 was installed on Xiaomi `23122PCD1I`; Android reports version code
  `2020`, its process remained alive after launch, and logcat showed no app
  crash. The Motorcycle/Car two-device flow still needs physical validation.

## Build 20 APK

`ridegether_v2/pubspec.yaml` is `1.0.0+20`. The ARM64 release APK reports
package `app.ridegether.mobile`, version name `1.0.0`, and split version code
`2020`.

- `ridegether_v2/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`
- Size: 47,687,381 bytes
- SHA-256: `AB6F87BE234C171D06EFCF11E4282C0FAE1E15D72DE5B6880DA58D5F17F6882E`
- The embedded intro MP4 SHA-256 is
  `1B6138DF07E5CF5ECBE26432CFB21279FC35218B2B12D1D8B552B815CBCF22DF`,
  exactly matching the supplied source file.

This artifact is installed on the connected Xiaomi test phone.

## Release limitations

- The current release build uses the debug signing key for internal testing. A
  Play release needs a private upload keystore and its certificate fingerprints
  registered with the restricted Google Android API key.
- SOS alerts currently cover foreground riders with an active app process.
  Reliable delivery when the app is killed or the device is locked requires a
  push-notification service, notification channels, and device validation.
- Complete the two-device resilience checks for network loss/reconnect,
  stale-state recovery, marker removal, leave/end, and long ride sessions before
  wider rollout.
