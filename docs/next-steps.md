# RideGether V2 — Next steps

The live Supabase backend, Android Stage 2 navigation implementation, and locally signed release APKs are complete. See [android-live-progress.md](android-live-progress.md) for verification evidence.

## 1. Verify the Android key restriction

In Google Cloud, confirm the Android key uses the exact package `app.ridegether.mobile` and debug SHA-1 `BB:D2:B1:9F:47:32:FE:26:BB:54:DA:42:83:BD:E8:B1:C3:CD:F6:2F`. The earlier setup summary contained `app.ridgether.mobile`, which would reject this APK.

The Android key remains only in the git-ignored `android/app/secrets.properties`. The backend key remains only in the Supabase secret `GOOGLE_WEB_SERVICES_API_KEY`.

## 2. Install on a physical Android phone

Most current phones use the ARM64 build. With USB debugging enabled:

```powershell
adb install -r .\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk
```

When the native terms dialog appears, tap **Got It**. The corrected Android key now authorizes the plugin to initialize navigation. Validate map rendering, GPS guidance, voice prompts, background guidance, and off-route rejoin on a phone.

## 3. Run the two-phone ride test

- Create a ride on the leader phone and join from a second phone.
- Select a generated route and start the ride.
- Confirm the waiting rider moves automatically into navigation with the same canonical route.
- Drive off-route far enough for three consecutive samples over 60 m, then confirm forward rejoin.
- Confirm rider leave and leader end both close navigation cleanly.

## 4. Later work

- Replace debug signing with a private upload keystore before Play Store publication, and add its SHA-1 to the Android key restriction.
- Stage 3: realtime group markers, presence, and working safety/SOS actions.
- Stage 4: route changes, deep links, store hardening, and release automation.
- iOS: build and test on macOS after the Android flow is accepted.
