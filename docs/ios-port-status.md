# RideGether iOS port status

Last updated: 2026-09-24

This is the implementation map for Track B in
`docs/superpowers/plans/2026-09-24-android-release-ios-roadmap.md`. It records
what is already shared, what requires an iOS adapter, and the first checks to
run on a Mac. Do not recreate working Flutter/backend features in Swift.

## Current build baseline

- Bundle identifier: `app.ridegether.mobile`
- Minimum iOS version: 16.0
- Flutter package version: `1.0.0+20`
- Google Navigation integration: vendored `packages/google_navigation_flutter`
- iOS dependency integration: Swift Package Manager; no Podfile by design
- Google iOS key: `ios/Flutter/Secrets.xcconfig`, ignored by Git
- Public Supabase client configuration: existing Dart defines used by Android
- Backend: existing `ride-api-v2`; no iOS-specific backend is required

`Info.plist` now declares the active-ride background location, when-in-use
location, camera, and selected-photo purposes. The visible product name is
`RideGether`. `test/ios/ios_build_contract_test.dart` protects these settings
and the ignored Google key injection.

## Feature matrix

| Feature | Existing shared implementation | iOS work still required |
|---|---|---|
| Intro, logo, theme, home | Flutter assets and widgets | Verify video playback, skip gesture, safe areas, and launch transition on iPhone/iPad. |
| Anonymous auth | `supabase_flutter`, `AuthBootstrap` | Verify keychain/session behavior after install, restart, and reinstall. |
| Create/join/waiting room | Flutter controllers/screens and `ride-api-v2` | Device UI and lifecycle validation only. |
| Current-location origin | `CurrentLocationProvider`, `permission_handler`, `geolocator` | Validate precise/reduced accuracy, denied/forever-denied, disabled GPS, and Settings return. |
| Place autocomplete/details | Backend Places calls with device location bias | Validate iPhone location bias and keyboard/results behavior. |
| Car/motorcycle route selection | Shared backend route alternatives and Flutter map UI | Validate Google map rendering, polylines, selection, camera bounds, and two-wheeler support on iOS. |
| Navigation terms/guidance | `GoogleNavigationService` already has a non-Android terms/session path | Build against the iOS SDK, accept terms, start/stop guidance, reroute, GPS recovery, and confirm muted-by-default audio. |
| Live rider locations/markers | Supabase private Realtime, `LiveStatePublisher`, `GroupRideController`, shared marker overlay | Validate marker rendering/performance and background publication on iPhone. |
| Chat/history | Shared API, Realtime events, Flutter chat UI | Implement native notification/sound delivery for iOS lifecycle states. |
| SOS state and route distance | Shared backend, domain model, and `RideAlertCoordinator` | Implement `RideAlertPlatform` for iOS so coordinator recovery, urgent audio, local acknowledgement, notification actions, and durable pending sync work. |
| Avatar | Shared picker/repository/image processing/storage | Verify camera/photo permissions and iOS picker results. |
| Leave/end/cleanup | Shared session controller and navigation disposal | Verify background location, audio, notifications, Realtime, and guidance stop on every exit path. |
| Play Integrity | Android-only by design | Keep absent on iOS; backend operations must continue when no Play token is attached. |
| Android Auto | Android-only | No iOS implementation. CarPlay is a separate entitlement project. |

## Native boundaries found

1. `lib/main.dart` restores active rides only through
   `AndroidRideAlertPlatform`; iOS needs equivalent durable identity recovery.
2. `LiveRideSessionScreen` supplies no alert platform on iOS. Consequently,
   `RideAlertCoordinator` is not created there and native message/SOS delivery,
   local SOS acknowledgement, and snapshot recovery are unavailable.
3. `GoogleNavigationService` uses Android diagnostic MethodChannels only for
   Android-specific initialization; its iOS terms flow already uses the shared
   Google Navigation Flutter API.
4. Realtime, route state, rider markers, route progress, chat data, SOS data,
   and Flutter UI are platform-neutral and should remain shared.
5. Reliable alerts after iOS terminates the process require APNs/server push;
   Supabase Realtime alone cannot guarantee terminated-app delivery. That is a
   separate capability decision, not part of the first foreground/background
   adapter.

## First Mac checkpoint

1. Install the repository-pinned Flutter SDK and a compatible Xcode.
2. Copy `ios/Flutter/Secrets.xcconfig.example` to
   `ios/Flutter/Secrets.xcconfig` and insert the iOS-restricted Maps/Navigation
   key. Do not reuse the Android or backend key.
3. Run `flutter pub get` and open `ios/Runner.xcworkspace` in Xcode.
4. Select the Apple team for `app.ridegether.mobile` without changing the
   bundle identifier or iOS 16 target.
5. Resolve Swift packages, then run on an iOS 16+ simulator.
6. Run on a physical iPhone because Navigation SDK, GPS, background location,
   camera, notifications, and audio cannot be accepted from simulator-only
   evidence.
7. Capture the first actual compiler/runtime error before changing the vendored
   plugin or project structure.

## Implementation order after the first build

1. Fix only proven Xcode/SPM/Google SDK build issues.
2. Validate shared create/join/route/navigation flow.
3. Add an iOS `RideAlertPlatform` with testable wire/storage behavior.
4. Add notification and audio-session behavior.
5. Validate chat and SOS between one Android phone and one iPhone.
6. Run the full cross-platform lifecycle matrix in `docs/ios-test-checklist.md`
   once that checklist is created during Track B5.
