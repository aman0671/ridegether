# Android Release and iOS Delivery Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Finish RideGether's trusted Android release and motorcycle Android Auto validation when Play Console is available, then deliver the same core ride experience on iOS and prepare it for TestFlight and App Store review.

**Architecture:** Keep Flutter, Supabase, the canonical ride/route model, Realtime, and `ride-api-v2` as the shared core. Add only the iOS-native boundaries that cannot be shared. Treat CarPlay as a separate Apple-entitlement workstream.

**Tech Stack:** Flutter/Dart, Android/Kotlin, Android for Cars App Library, Google Navigation SDK, Supabase, iOS 16+, Swift/Xcode/Swift Package Manager, TestFlight, Google Play Console, App Store Connect.

**Spec:** `docs/superpowers/specs/2026-09-13-ridegether-v2-design.md`

## Global constraints

- Do not redo Android phases 1–20 or refactor working ride behavior during release work.
- Keep Android package and iOS bundle ID `app.ridegether.mobile`, Android API 24+, and iOS 16.0+.
- Keep `ride-api-v2` as the only live Edge Function. Never restore legacy `ride-api`.
- Never commit API secrets, service credentials, signing passwords, or private keystores.
- Keep `GOOGLE_WEB_SERVICES_API_KEY` only in Supabase secrets.
- Apply database migrations before dependent Edge Function code. On the corporate network, use Supabase Dashboard SQL Editor because `supabase db push` hangs.
- Do not submit or publish to either store without explicit owner approval.
- Real-vehicle Android Auto testing must use a Google Play-installed build; sideloading is not a valid Car App Library test.
- CarPlay is outside the initial iOS phone build because it requires Apple's navigation entitlement and approval.

## Baseline — do not repeat

| Area | State |
|---|---|
| Android phone | Create/join, nearby place search, car/motorcycle routes, route-map selection, waiting room, navigation, rider markers, chat history, SOS, audio, intro, and themed UI are implemented and device-tested. |
| Backend | `ride-api-v2` version 14 is live. Authorization, rate limits, Realtime membership, security logging, message cleanup, and the entitlement read model exist. |
| Android hardening | Phases 1–20 are complete. Release signing, R8, HTTPS-only configuration, secret separation, and focused security reviews are done. |
| Android Auto DHU | Pass. Navigation template, map, messages, back navigation, SOS, and audio synchronization have been exercised. |
| Motorcycle Android Auto | Blocked by distribution. The installed package reports `installer=null`; real Android Auto exposes only its notification surface. A Play-trusted install is required. |
| Play work | Phases 21–26 and Play-dependent Integrity validation wait for the Play Console account. |
| iOS | The iOS 16 scaffold and bundle ID exist, but no macOS build or iPhone validation has occurred. |

## Review focus

- Play signing must not break Maps/Navigation authorization; add the actual Play delivery certificate SHA-1.
- The Play-installed build must show the RideGether navigation template on the motorcycle display.
- iOS must handle denied/reduced location, GPS loss, network loss, backgrounding, reconnect, and ride cleanup.
- Android and iOS must share the same ride, route version, member locations, messages, and SOS state.
- Ride end/leave must stop location sharing, subscriptions, navigation, and urgent SOS audio.

---

## Track A — Android Play release

### Task A1: Play identity, signing, and Integrity

**Files:** Review `ridegether_v2/android/app/build.gradle.kts`, `ridegether_v2/android/key.properties.example`, and `docs/pre-play-release-test-checklist.md`.

- [ ] Create the Play app for `app.ridegether.mobile` and enroll in Play App Signing.
- [ ] Record upload and Play app-signing certificate fingerprints without storing credentials.
- [ ] Add the Play delivery SHA-1 to the Android-restricted Maps/Navigation key while retaining existing debug/upload entries.
- [ ] Link the correct Google Cloud project, enable Play Integrity, grant its service account, and store its JSON only as Supabase secret `GOOGLE_PLAY_INTEGRITY_SERVICE_ACCOUNT`.
- [ ] Replace the Integrity Cloud Project Number placeholder and keep server mode `observe` until real Play verdicts are verified.

**Exit:** Play can distribute the app, Google SDK authorization survives re-signing, and Integrity can be observed without blocking rides.

### Task A2: Compliance and version-one product decision

**Files:** Review/update `.superpowers/sdd/2026-09-23-production-readiness/phase21-play-store-compliance.md` and `docs/pre-play-release-test-checklist.md`.

- [ ] Verify Data Safety, background location, notifications, account deletion, app access, ads, target audience, content rating, and privacy-policy answers against actual behavior.
- [ ] Decide whether version one is free with no trial/subscription/ads. If yes, keep Phases 8–11 disabled and exclude those claims from store copy.
- [ ] If monetization is required now, finish the server-authoritative trial/billing/ads work and its Play testing before release.
- [ ] Apply retention cleanup only after its periods and destructive behavior are approved.

**Exit:** Store declarations match the product that will ship.

### Task A3: Production bundle

**Files:** Review `ridegether_v2/pubspec.yaml` and `ridegether_v2/android/app/build.gradle.kts`; create the AAB and obfuscation symbols locally only.

- [ ] Choose a new unique build number/versionCode and confirm versionName.
- [ ] Run targeted Android/backend tests, then build the signed minified AAB with obfuscation and private split-debug-info output.
- [ ] Inspect package ID, SDK levels, architectures, release certificate, permissions, placeholders, and absence of backend secrets.
- [ ] Ignore the interrupted 2026-09-23 release build; it produced no valid release artifact.

**Exit:** An inspected production AAB and privately retained symbols exist.

### Task A4: Internal test and motorcycle validation

**Files:** Record results in `docs/android-auto-test-checklist.md` and `docs/pre-play-release-test-checklist.md`.

- [ ] Upload to Play Internal Testing. Internal App Sharing may be used for an earlier smoke test, but record its separate signing certificate.
- [ ] Remove the ADB build if necessary and install only from the Play tester link; verify Google Play is the installer.
- [ ] Test launch, auth, create/join, Places, route choice, navigation, markers, chat, SOS, avatar, leave/end, lifecycle, network loss, and GPS recovery.
- [ ] On the motorcycle display test map, guidance, markers, messages, SOS, audio synchronization, and exit navigation.
- [ ] If the trusted build fails, capture ADB logs during the physical connection before changing Car App code.
- [ ] Verify Integrity verdicts in observe mode before proposing enforcement.

**Exit:** The Play-installed phone and motorcycle matrix passes, closing the current Android Auto blocker.

### Task A5: Regression, listing, and submission gate

- [ ] Run complete Flutter, Android, backend, and targeted security suites once against the release candidate.
- [ ] Prepare factual app name, descriptions, icon, feature graphic, screenshots, support email, and privacy-policy URL.
- [ ] Produce the final release-gate table with evidence.
- [ ] Stop for explicit approval before production submission or rollout.

---

## Track B — iOS phone application

### Task B1: Mac, Xcode, Apple, and Google setup

**Status:** Windows-side project/configuration preparation completed 2026-09-24; Mac, Apple account, signing, Google iOS key, simulator, and physical-iPhone steps remain.

**Files:** Review `ridegether_v2/ios/Runner.xcodeproj/project.pbxproj` and `ridegether_v2/ios/Runner/Info.plist`; create ignored `ridegether_v2/ios/Flutter/Secrets.xcconfig`.

- [ ] Use a Mac with the repository's Flutter version, a compatible Xcode, an iOS 16+ runtime, and an Apple Developer account.
- [ ] Preserve the vendored `google_navigation_flutter` and Swift Package Manager setup; do not regenerate the project or add a Podfile casually.
- [ ] Register bundle ID `app.ridegether.mobile`, configure development/distribution signing, and create the App Store Connect record.
- [ ] Enable Maps SDK for iOS and Navigation SDK for iOS. Create a separate iOS-restricted key for this bundle ID and inject it through ignored xcconfig.
- [ ] Inject the existing Supabase client URL/anon key without adding backend credentials.
- [ ] Launch the unchanged Flutter shell on simulator and a physical iPhone.

**Exit:** The app builds and launches on iPhone with correct signing and secret injection.

### Task B2: Shared/platform feature matrix

**Status:** Complete 2026-09-24. Detailed evidence is in `docs/ios-port-status.md`.

**Files:** Review only affected files under `ridegether_v2/lib/features/` and native boundaries under `ridegether_v2/ios/Runner/`.

- [x] Map intro/home, create/join, current location, Places, routes, waiting room, navigation, markers, chat/history, SOS, audio, avatar, leave/end, and reconnect.
- [x] Identify every Android MethodChannel/service dependency and define its bounded iOS adapter.
- [x] Reuse Flutter/domain/backend code wherever possible.
- [x] Keep Android Auto and Play Integrity Android-only; neither may block iOS calls.

**Exit:** Every feature is classified as shared or assigned to a specific iOS adapter.

### Task B3: iOS maps, permissions, location, and navigation

**Files:** Modify `ridegether_v2/ios/Runner/AppDelegate.swift`, `Info.plist`, project capabilities, and focused Flutter tests only as required.

- [ ] Initialize Google Maps/Navigation from the xcconfig key.
- [ ] Add accurate when-in-use/background location purpose strings and only required background modes.
- [ ] Handle denied, approximate, disabled, lost, and restored location states.
- [ ] Validate current-location origin, route alternatives, canonical selection, navigation terms, guidance, rerouting, stop, and muted-by-default audio.
- [ ] Verify background/foreground behavior and stop location publication on leave/end.

**Exit:** An iPhone can complete a ride without Android-specific native channels.

### Task B4: iOS chat, notifications, SOS, and audio

**Files:** Add focused Swift adapters under `ridegether_v2/ios/Runner/`, implement existing platform abstractions under `lib/features/ride_alerts/`, and add focused tests.

- [ ] Implement notification permission/presentation for supported foreground/background lifecycle states.
- [ ] Reproduce the pleasant message cue and urgent SOS behavior under iOS audio-session rules.
- [ ] Stop local SOS sound immediately on acknowledgment even offline and synchronize later.
- [ ] Preserve active-ride chat through leave/rejoin and discard it only when the ride ends.
- [ ] Validate SOS sender, fastest-route distance, view rider, acknowledge, and authorized resolve.
- [ ] Document that reliable terminated-app delivery requires a later APNs/server-push phase; Realtime alone cannot guarantee it.

**Exit:** Android and iOS riders exchange chat/SOS correctly in supported lifecycle states.

### Task B5: Cross-platform validation

**Files:** Create `docs/ios-test-checklist.md`.

- [ ] Test Android leader+iOS rider, iOS leader+Android rider, and two iPhones.
- [ ] Verify route/version, members, markers, chat, SOS, acknowledgment, leave/end, reconnect, and cleanup.
- [ ] Exercise poor/no internet, GPS loss/recovery, permissions, background/foreground, phone lock, restart, and late join.
- [ ] Record device/OS versions, latency, failures, and fixes.

**Exit:** Both platforms interoperate for a complete ride.

---

## Track C — App Store and later CarPlay

### Task C1: TestFlight and App Store

- [ ] Prepare factual App Store privacy, background-location justification, account deletion, export compliance, rating, support/privacy URLs, screenshots, and metadata.
- [ ] Archive a signed Release build in Xcode, upload symbols, and distribute through TestFlight.
- [ ] Retest install, Maps/Navigation, permissions, mixed-platform rides, chat, SOS, and lifecycle from the TestFlight build.
- [ ] Run final Flutter/iOS/backend regression once and present an App Store release gate.
- [ ] Stop for explicit approval before submission.

### Task C2: CarPlay as a separate entitlement project

- [ ] Apply to Apple for the CarPlay navigation-app entitlement.
- [ ] Recheck Google Navigation SDK/Flutter CarPlay support at implementation time.
- [ ] After approval, write a dedicated CarPlay plan for templates, map/guidance, safe message/SOS actions, audio state, and distraction compliance.
- [ ] Validate on CarPlay simulator and a physical head unit before shipping the entitlement-enabled build.

## Execution order

1. While Play Console is unavailable, start B1–B2 on a Mac.
2. Complete B3–B5 and mixed Android/iOS testing.
3. When Play Console is ready, complete A1–A4 and validate the motorcycle display.
4. Complete A5 for Android release approval.
5. Complete C1 for iOS release approval.
6. Start C2 only after Apple grants CarPlay access.

## Deferred decisions

- Trial, subscriptions, and ads stay disabled unless selected for version one.
- Integrity stays in observe mode until Play verdicts are validated and enforcement is approved.
- Automated retention deletion awaits approval.
- Tablet visual polish remains deferred.
- CarPlay does not block the first iOS phone release.
