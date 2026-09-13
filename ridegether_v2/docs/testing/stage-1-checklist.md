# Stage 1 — End-to-End Verification Checklist

Run this checklist whenever Stage 1 changes land, before calling Stage 1 "done".

## 1. Automated checks

Run from `ridegether_v2/`:

```bash
flutter analyze
flutter test
deno test supabase/functions/ride-api
```

| Check | Status | Notes |
| --- | --- | --- |
| `flutter analyze` | ✅ Pass | No issues found. |
| `flutter test` | ✅ Pass | 23/23 tests passed. |
| `deno test supabase/functions/ride-api` | ✅ Pass | 23/23 tests passed (7 route_helpers + 16 contract). |

Last run: 2026-09-13.

## 2. Android leader + iPhone rider (manual, needs real devices)

- [ ] Create a ride on Android, search places, select a route, confirm it.
- [ ] Join the code from iPhone.
- [ ] Confirm both devices show the same waiting-room route summary (destination, distance, ETA).

**Status: not yet run.** Blocked on this machine — no Android SDK/emulator installed and no
macOS/Xcode available for iOS builds. Requires real devices or emulators plus the real,
API-restricted Google Maps/Navigation keys (Task 9 Steps 1-2, 5) before this can be exercised.

## 3. Late-join routing (manual, needs real devices)

- [ ] Start the ride on Android.
- [ ] Join from iPhone after status is `active`.
- [ ] Confirm the iPhone app routes directly to the `/live` placeholder, never showing the
      waiting-room title.

**Status: covered by automated widget tests** (`test/rides/ride_flow_widget_test.dart`,
`test/rides/late_join_routing_test.dart`) using a faked backend. **Not yet confirmed on real
devices** — same blocker as above.

## 4. Raw backend errors never appear

- [ ] Try an ended ride code and confirm the UI says
      "This ride has ended or no longer exists." (never a raw backend code like `ride_not_found`).

**Status: covered by automated tests** (`ApiFailure.fromBackendCode` mapping in
`test/rides/ride_api_test.dart`; end-to-end in `test/rides/late_join_routing_test.dart`).

## 5. Outstanding remote/manual setup before this checklist can be fully completed

- [ ] Apply the `20260901_baseline_schema_reconstructed.sql` and `20260913_ride_routes.sql`
      migrations to the real Supabase project (remote change — requires explicit approval).
- [ ] Deploy the `ride-api` Edge Function to the real Supabase project, with `GOOGLE_WEB_SERVICES_API_KEY`
      set as a function secret and `verify_jwt` enabled (remote change — requires explicit approval).
- [ ] Enable Navigation SDK/Maps SDK (Android + iOS) and Routes/Places API (New) in the Google Cloud
      project; create the Android- and iOS-restricted Maps keys (remote change — requires explicit
      approval).
- [ ] Install Android Studio/Android SDK (or otherwise get an Android device/emulator) to run real
      builds; iOS builds require a Mac or a cloud macOS CI.
