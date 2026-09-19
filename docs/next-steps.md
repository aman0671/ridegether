# RideGether V2 — Next steps

The live Supabase backend, Android navigation, route selection, and live remote-rider markers are running on the Galaxy tablet and Android phone. See [android-live-progress.md](android-live-progress.md) for build and verification evidence.

## 1. Add SOS and group messages

Implement the vertical slices in [the SOS and group messages plan](superpowers/plans/2026-09-19-sos-group-messaging.md). This work uses durable `ride_events` plus the existing private realtime ride channel, adds SOS acknowledgement/resolution, and reduces the normal remote-rider marker from 96 x 122 to 72 x 92.

Break and message are one feature: one composer contains break-related presets, general presets, and a custom message field limited to 120 characters. Voice chat, automatic emergency-service calling, and automatic group rerouting remain deferred.

## 2. Complete private-realtime production configuration

In Supabase Dashboard → Realtime Settings, turn **Allow public access** off. The app already uses a private topic and membership-based policies, but this project setting is still a production gate.

## 3. Run resilience and alert testing

- Verify delayed/stale marker state and recovery after temporary network loss.
- Verify leave/end/logout removes remote markers and stops sharing.
- Verify SOS in both directions, acknowledgement, resolution, missing/stale location, and duplicate suppression.
- Verify every message preset, custom text validation, and message rate limiting.
- Verify foreground, locked-screen, permission-denied, and reconnect alert behavior.
- Confirm the 72 x 92 marker remains legible without covering the route on both devices.

## 4. Later work

- Replace debug signing with a private upload keystore before Play Store publication, and add its SHA-1 to the Android key restriction.
- Add route-progress left-behind alerts and Regroup behavior.
- Stage 4: route changes, deep links, store hardening, and release automation.
- Add FCM/APNs before claiming SOS delivery when the app process is closed.
- iOS: build and test on macOS after the Android flow is accepted.
