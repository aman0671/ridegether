# Android live build progress

Last verified: 2026-09-19

Branch: `feat/live-rider-markers`

Current test artifact: Android build 18

## Current functionality

- Live Supabase create/join/start/end ride flow with private ride channels.
- Google Places autocomplete, current-location origin, server-side Routes API,
  map-first alternative-route selection, and embedded turn-by-turn navigation.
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

## Live backend

- Applied the additive `ride_events_v2` production migration from
  `ridegether_v2/supabase/migrations/20260919000000_ride_events.sql`. It
  preserves and backfills the existing legacy event rows.
- Deployed active `ride-api-v2` version 6 with JWT verification (function id
  `14d8172e-9d97-4d5f-a521-684b5e3cc62c`).
- The API enforces active membership, SOS idempotency, one unresolved SOS per
  member, message validation/rate limiting, and acknowledge/resolve permissions.
- The backend Google key remains only in the Supabase secret
  `GOOGLE_WEB_SERVICES_API_KEY`.
- The dashboard-only Supabase Realtime **Allow public access** setting still
  needs an authorized operator to confirm it is off before production rollout.

## Verification

- `flutter analyze`: no issues.
- `flutter test`: 147 tests passed.
- `deno test supabase/functions/ride-api-v2/ride_api_contract_test.ts`: 41 tests
  passed.
- `git diff --check`: clean.
- Build 16 passed a two-device smoke test on a Samsung Galaxy Tab S9 FE+
  (`SM-X610`, Android 15/API 35) and Xiaomi `23122PCD1I` (Android 15/API 35).
- Build 18 has automated verification and still needs the SOS, Message, map
  focus, and smaller-marker flows checked on both physical devices.

## Build 18 APK

`ridegether_v2/pubspec.yaml` is `1.0.0+18`. The universal release APK reports
package `app.ridegether.mobile`, version name `1.0.0`, and version code `18`.

- `ridegether_v2/build/app/outputs/flutter-apk/app-release.apk`
- Size: 93,653,240 bytes
- SHA-256: `EA0D6FBD453CD6B15FD5A100663E9164F642DD2A8736150ACA6E7BC08FD763EB`

No Android device was attached when this artifact was produced, so it has not
yet been installed.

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
