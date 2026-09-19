# Android live build progress

Last verified: 2026-09-19
Branch: `feat/live-rider-markers`
Scope: Android live APK with Stage 2 turn-by-turn navigation, live other-rider
markers, profile photos, and private Realtime. iOS and safety actions are
deferred.

## Completed

- Applied the tracked additive migration
  `ridegether_v2/supabase/migrations/20260918000000_live_rider_markers.sql`.
  Its byte-identical deployment copy,
  `ridegether_v2/supabase/deploy/live_rider_markers.sql`, was applied to
  production, where Supabase recorded migration-history ID
  `20260918185852_live_rider_markers`; the reconstructed baseline was not
  applied. Read-back confirms `ride_members.avatar_path`, the non-public
  `ride-avatars` bucket, five Storage policies, and the two `realtime.messages`
  policies.
- Repository review confirms the only Realtime channel is
  `ride:<rideId>:live`, created with `private: true`; no client uses public
  Realtime topics. The Supabase connector used for this release has no callable
  operation for the dashboard's Realtime **Allow public access** setting, so
  the setting could not be checked or changed programmatically. Before any
  device rollout, an authorized dashboard operator must open RideGether >
  Realtime Settings and turn **Allow public access** off, then verify private
  channel joins against the deployed `realtime.messages` RLS policies.
- Deployed `ride-api-v2` version 4 with JWT verification (function id
  `14d8172e-9d97-4d5f-a521-684b5e3cc62c`).
- Authenticated production smoke passed: the repository script passed 18
  checks, and a focused clean-up smoke passed seven checks for active-member
  `state`, `set_avatar`, `location`, non-member `not_a_member`, and ride end.
- Final source checks passed: `flutter analyze` reported no issues,
  `flutter test` passed 141 tests, and `deno test
  supabase/functions/ride-api-v2 --allow-env --allow-net` passed 46 tests.

- Reconciled the app with the existing Supabase project without replacing the legacy `ride-api`.
- Applied the additive `android_live_navigation_v2` migration and deployed active Edge Function `ride-api-v2` version 3 with JWT verification.
- Kept the backend Google key exclusively in the Supabase secret `GOOGLE_WEB_SERVICES_API_KEY`.
- Verified live Places autocomplete, place details, Routes candidates, canonical route selection, ride start, late join, membership authorization, ride end, and cleanup.
- Added anonymous-auth bootstrap, recoverable network errors, waiting-room polling, and remote transition into an active ride.
- Added embedded Google Navigation, location permission handling, first-location startup, canonical route guidance, off-route detection, forward rejoin, and arrival handling.
- Added a Current location origin, coordinate-based server routing, and a map-first route picker that draws every alternative, selects routes directly from their map lines, and highlights the selected route with origin/destination markers.
- Navigation uses the supported Flutter plugin initialization path with the corrected Android API-key authorization.
- Added leader end-ride and rider leave-ride behavior; an ended or revoked session exits navigation.
- Verified 52 Flutter tests, clean `flutter analyze`, and 34 Deno tests.

## Release APKs

The build-17 release completed on 2026-09-19 using
`scripts/build-android.ps1`. `pubspec.yaml` is `1.0.0+17`; the arm64 split APK
reports package `app.ridegether.mobile`, `versionName=1.0.0`, and
`versionCode=2017` (Flutter adds the arm64 ABI split prefix). The required
Navigation SDK R8 rule for
`com.google.android.libraries.navigation.internal.alt.ax` remains present.
This APK was built from source commit `41a0c85` and adds dynamic route-count
wording, an all-rider join-code dialog, a Navigation SDK audio mute toggle, and
smaller remote-rider markers.

- `ridegether_v2/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` —
  38,678,298 bytes; SHA-256
  `AD5C9BF14196955AAB44BA1BD8368AD127FB855F64E074E9B0E89C5EF9164190`
- `app-armeabi-v7a-release.apk` — 33,189,482 bytes
- `app-x86_64-release.apk` — 40,699,126 bytes

The locally signed release build number 7 completed on 2026-09-17. Each artifact contains package `app.ridegether.mobile`, populated Maps metadata, and signing SHA-1 `BB:D2:B1:9F:47:32:FE:26:BB:54:DA:42:83:BD:E8:B1:C3:CD:F6:2F`. Live APKs are built through `scripts/build-android.ps1`, which validates and embeds the git-ignored live configuration.

- `app-arm64-v8a-release.apk` — current physical Android phones
- `app-armeabi-v7a-release.apk` — older 32-bit ARM phones
- `app-x86_64-release.apk` — x86_64 emulators

Use the SHA-256 recorded above to verify the arm64 test artifact.

An initial physical two-device smoke passed on 2026-09-19 using the same arm64
build 16 on a Samsung Galaxy Tab S9 FE+ (`SM-X610`, Android 15/API 35) and a
Xiaomi `23122PCD1I` (Android 15/API 35). The phone created the ride, the tablet
joined, and the user confirmed the live ride worked correctly on both devices.
ADB logs showed successful Navigation SDK, map, sensor,
foreground-notification, audio, and TTS startup with no fatal exception on
either device. The phone logged a caught `ViewNotFoundException` while clearing
an overlay after its map view was already removed; cleanup continued and the
user observed no failure. Build 17 has passed automated verification but has
not yet been installed on a physical device.

Complete the remaining resilience acceptance before wider rollout: verify photo
and initials markers; movement without duplicates; delayed/stale states under
network loss; snapshot recovery after reconnect; and marker removal on
leave/end. Confirm the Google Android key restriction uses the exact package
`app.ridegether.mobile`; the earlier supplied summary contained the typo
`app.ridgether.mobile`.

## Release limitation

The release build currently uses the debug signing key so it can be installed for internal testing. A Play Store release needs a private upload keystore and its SHA-1 added to the Android Google API key restriction.

Safety actions remain deferred. The app does not show a nonfunctional SOS
control.
