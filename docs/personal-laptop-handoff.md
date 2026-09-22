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

## Android Auto physical-display finding

Physical motorcycle display evidence on 2026-09-22 shows RideGether's
notification surface with the text **“No new messages during this drive”** and
a microphone action. This is not RideGether's `NavigationTemplate`.

The packaged release APK was inspected with `aapt2`. It contains the exported
`RideGetherCarAppService`, `androidx.car.app.CarAppService` action,
`androidx.car.app.category.NAVIGATION` category, automotive descriptor,
navigation-template permission, and surface permission. Those declarations
match the Google Navigation Flutter 0.11.1 example closely enough for host
discovery.

The actual blocker is the install source. Android's official testing guidance
says apps tested in real vehicles must come from a trusted source such as
Google Play. Android Auto's **Allow unknown sources** developer option does not
apply to apps built with the Android for Cars App Library, although it does
apply to messaging notifications. The sideloaded RideGether APK is therefore
hidden as a navigation app on the physical host while its notification surface
can still appear. See
<https://developer.android.com/training/cars/testing#test-real-vehicles>.

Continue validation in this order:

1. Use the Desktop Head Unit for local sideloaded development and verify that
   `RideGetherCarAppService`, `RideGetherCarSession`, and
   `RideGetherNavigationScreen` are created and render the map/template.
2. Configure Play App Signing and an upload key, then distribute a build through
   Play Internal App Sharing or an Internal Test Track for the real motorcycle
   display. Production rollout is not required for this test.
3. Add the certificate SHA-1 used to sign the Play-delivered test build to the
   Android-restricted Google Maps/Navigation API key before testing navigation.
4. If DHU or the trusted Play build still fails, capture ADB logs for the car
   service/session/surface lifecycle and add a regression test for that specific
   failure before changing production code.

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

1. Validate Android Auto through DHU, then through a trusted Play internal
   distribution on the physical motorcycle display.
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
