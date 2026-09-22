# RideGether personal-laptop handoff

Last updated: 2026-09-22

## Resume point

- Branch: `feat/live-rider-markers`
- Handoff base commit before this document: `e5a1958f711e758c023246a3922d399de987ae67`
- Repository root contains the Flutter app in `ridegether_v2/` and project
  documentation in `docs/`.
- The working tree was clean before this handoff document was added.
- Do not start from `main`; continue on `feat/live-rider-markers`.

After cloning on the personal laptop:

```bash
git checkout feat/live-rider-markers
cd ridegether_v2
flutter pub get
flutter test --no-pub
deno fmt --check supabase/functions/ride-api-v2
deno test supabase/functions/ride-api-v2 --allow-env
```

Use Temurin JDK 21 for Android/Gradle. The corporate machine's default Java 11
is too old, while Android Studio's Java 25 breaks an upstream Mockito-based
plugin self-test. The app-owned native checks are:

```powershell
cd ridegether_v2/android
./gradlew.bat :app:testDebugUnitTest :app:lintRelease --no-daemon
```

## Current product state

The Android app supports:

- live Supabase create, join, waiting-room, start, leave, and end flows;
- current-location origin and nearby-biased Places autocomplete without a
  fixed country restriction;
- Google route alternatives for Motorcycle and Car, map route selection, and
  canonical turn-by-turn navigation;
- leader-only `Choose another route` in the Waiting Room, with the current
  route preserved until a replacement is confirmed;
- rider names in the Waiting Room and copyable join codes for every rider;
- live markers for other riders using profile photos or initials;
- Message/Break presets and custom messages;
- SOS with sender, fastest-road-route distance/ETA, local acknowledgement,
  offline acknowledgement recovery, and an urgent independent alarm;
- navigation audio that always starts muted for a new ride, is never persisted,
  and may be unmuted for the current ride only;
- GPS searching, loss, location-settings, and automatic-recovery UI without
  stopping guidance, live sharing, Message, or SOS;
- the approved intro video, static logo fallback, themed screens, and a
  full-screen touch to skip the intro without a visible hint;
- an Android Auto implementation intended to share navigation, rider markers,
  Message, SOS, navigation mute, and End navigation with the phone.

The pre-Play work is documented in
`docs/pre-play-release-test-checklist.md`. The broader roadmap is in
`docs/next-steps.md`.

## Newly observed Android Auto issue

Physical motorcycle display evidence on 2026-09-22 shows RideGether opening an
Android Auto message-style surface with the text **“No new messages during this
drive”** and a microphone action. The expected RideGether navigation map,
guidance, rider markers, and four ride actions are absent.

Treat this as an undiagnosed Android Auto integration issue. The screenshot
alone does not prove whether Android Auto selected the messaging entry point,
the navigation `CarAppService` failed to attach, the active ride/navigation
state was unavailable to the car host, or the host cached an older manifest.

First debugging pass on the personal laptop:

1. Install the same fresh ARM64 build on the phone and clear Android Auto's app
   cache/host connection only if needed for a controlled clean test.
2. Connect ADB before attaching Android Auto and capture logs for
   `app.ridegether.mobile`, `CarAppService`, `GoogleMapsCarAppService`,
   `AndroidAutoRideProjection`, and AndroidX Car App host/session callbacks.
3. Confirm the phone is already in an active ride with Navigation SDK guidance
   running before opening RideGether on the motorcycle display.
4. Inspect the installed manifest and host discovery to confirm the navigation
   car service, category metadata, permissions, and intent filters are present.
5. Determine which service/session Android Auto actually launches. Do not alter
   templates or manifest declarations until logs identify the selected entry
   point and attach failure.
6. Add a regression test for the diagnosed lifecycle/entry-point failure before
   changing production code, then repeat the real motorcycle-display test.

Existing Android Auto architecture and validation expectations are recorded in
`docs/android-auto-test-checklist.md` and
`docs/superpowers/specs/2026-09-21-android-auto-ride-alerts-design.md`.

## Verification evidence

At the current source revision:

- Flutter focused GPS/navigation/alert tests: 41 passed.
- Full Flutter suite: 263 passed.
- Edge Function formatting: 5 files clean.
- Edge Function tests: 85 passed.
- App-owned Android unit tests and release lint: passed under JDK 21.
- `git diff --check`: clean.
- ARM64 release APK built, installed with app data preserved, and launched on
  the connected phone.

Latest ARM64 diagnostic APK SHA-256:

`40D9A16D65C6E79F98F48A8265616C8347F54B90A111CF8163502AC796B1EAAA`

Build artifacts are ignored and will not be transferred by Git. Rebuild with:

```powershell
cd ridegether_v2
./scripts/build-android.ps1 -Mode release
```

## Remaining gates before Google Play

1. Diagnose and fix the Android Auto physical-display issue above.
2. Deploy the latest `ride-api-v2` Edge Function with JWT verification enabled,
   then smoke-test the nearby autocomplete bias. The corporate machine lacks
   Node, npm, npx, and the Supabase CLI, so this was not deployed there.
3. Complete the two-phone and Android Auto/DHU matrix in
   `docs/pre-play-release-test-checklist.md`; tablet visual review is deferred.
4. Resolve the corporate-machine Dart formatter/analyzer stall or rerun both on
   the personal laptop. Flutter compilation and tests pass, but those two static
   commands did not complete on the corporate machine.
5. Implement reliable closed-app/locked-device SOS delivery before claiming it
   in the Play listing.
6. Create a private upload keystore, configure non-debug release signing and
   Play App Signing, register Play signing fingerprints on the restricted
   Android Google key, verify target API 36, and build a signed AAB.
7. Prepare privacy/Data safety/permission declarations, Android Auto
   declarations, listing assets, internal testing, and the Play pre-launch
   report. Production publication requires explicit final approval.

## Local configuration that Git will not transfer

Never commit or paste these values into chat:

- `ridegether_v2/android/app/secrets.properties` containing the
  Android-restricted `MAPS_API_KEY`;
- `ridegether_v2/config/android.local.json` containing the public Supabase URL,
  publishable key, and `ride-api-v2` function name;
- Supabase authentication tokens or the server-side
  `GOOGLE_WEB_SERVICES_API_KEY` secret.

Recreate the first two local files on the personal laptop from their example
files. Keep the server Google key only in Supabase Edge Function secrets.

## Key recent commits

```text
e5a1958 docs: fix release plan whitespace
3bc31a2 docs: record pre-Play release validation
8904c75 feat: surface navigation GPS loss and recovery
3043fa3 fix: keep navigation mute state synchronized
087fe15 feat: bias place suggestions to the rider location
9fe2c80 feat: add Waiting Room route and code actions
d7f1e33 feat: allow the opening video to be skipped
4375aa5 docs: plan pre-Play release readiness work
b5b7921 docs: specify pre-Play release readiness work
```

Earlier Android Auto, alerts, live-marker, visual-theme, and navigation commits
are ancestors on the same branch and will be included when the branch is pushed.
