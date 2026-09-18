# Android live build progress

Last verified: 2026-09-17  
Branch: `feat/android-live-navigation`  
Scope: Android live APK with Stage 2 turn-by-turn navigation. iOS is deferred.

## Completed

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

The locally signed release build number 7 completed on 2026-09-17. Each artifact contains package `app.ridegether.mobile`, populated Maps metadata, and signing SHA-1 `BB:D2:B1:9F:47:32:FE:26:BB:54:DA:42:83:BD:E8:B1:C3:CD:F6:2F`. Live APKs are built through `scripts/build-android.ps1`, which validates and embeds the git-ignored live configuration.

- `app-arm64-v8a-release.apk` — current physical Android phones
- `app-armeabi-v7a-release.apk` — older 32-bit ARM phones
- `app-x86_64-release.apk` — x86_64 emulators
- `SHA256SUMS.txt` — artifact integrity hashes

No phone or Android emulator is currently connected, so installation, map rendering, Navigation SDK terms, GPS guidance, voice prompts, background guidance, and an actual off-route drive still require device verification. Confirm the Google Android key restriction uses the exact package `app.ridegether.mobile`; the earlier supplied summary contained the typo `app.ridgether.mobile`.

## Release limitation

The release build currently uses the debug signing key so it can be installed for internal testing. A Play Store release needs a private upload keystore and its SHA-1 added to the Android Google API key restriction.

Stage 3 group markers and safety actions remain deferred. The app does not show a nonfunctional SOS control.
