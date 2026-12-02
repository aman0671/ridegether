# Android Auto Rider Marker Size Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make Android Auto remote-rider markers visually match the phone marker footprint without changing phone rendering.

**Architecture:** Keep the existing shared bitmap renderer and make `GoogleGroupOverlayController` accept an explicit image pixel ratio with the current phone-compatible `2.0` default. `AndroidAutoRideProjection` supplies `3.0`, reducing only the Android Auto logical marker footprint while retaining the same bitmap detail and state styling.

**Tech Stack:** Flutter/Dart, `google_navigation_flutter`, Flutter test

**Spec:** `docs/superpowers/specs/2026-11-16-android-auto-rider-marker-size-design.md`

## Global Constraints

- Do not change phone marker size or appearance.
- Keep avatar/initials, name label, freshness ring, and SOS emphasis.
- Do not change rider data, animation, auth, backend, shared-runtime ownership, dependencies, app version, or production configuration.
- Do not commit, push, deploy, build/upload a release, or modify production Supabase.
- Validate the final physical appearance on DHU at a comparable phone/car map zoom.

## Review Focus

- A default phone overlay must still register every new or replacement image at `2.0`.
- Android Auto must register both initial and replacement images at `3.0`.
- Detach and reattach must not revert Android Auto to the phone ratio.
- A non-positive custom ratio must fail immediately rather than reach the map SDK.
- Phone and Android Auto overlay ownership and cleanup must remain independent.

---

### Task 1: Add surface-specific marker display density

**Files:**
- Modify: `.security-staging/publish/ridegether_v2/lib/features/group_riding/presentation/google_group_overlay_controller.dart`
- Modify: `.security-staging/publish/ridegether_v2/lib/features/ride_alerts/infrastructure/android_auto_ride_projection.dart`
- Test: `.security-staging/publish/ridegether_v2/test/group_riding/google_group_overlay_controller_test.dart`
- Test: `.security-staging/publish/ridegether_v2/test/ride_alerts/android_auto_ride_projection_test.dart`

**Interfaces:**
- Consumes: `GroupMarkerMap.registerImage(ByteData image, {required double imagePixelRatio})`.
- Produces: `GoogleGroupOverlayController(..., double markerImagePixelRatio = 2.0)` with a positive-value assertion; `AndroidAutoRideProjection` continues exposing its existing public API and internally supplies `3.0`.

- [ ] **Step 1: Add failing controller tests**

Add tests named `custom marker pixel ratio applies to initial and replacement images` and `rejects a non-positive marker pixel ratio`. Assert custom `3.0` is recorded for both registrations after an appearance change, while the existing default assertion remains `2.0`.

- [ ] **Step 2: Run the controller tests and verify RED**

Run: `flutter test test/group_riding/google_group_overlay_controller_test.dart`

Expected: FAIL because `markerImagePixelRatio` is not a constructor parameter.

- [ ] **Step 3: Parameterize `GoogleGroupOverlayController`**

Add `double markerImagePixelRatio = 2.0`, assert it is positive, store it, and use it in both image-registration paths instead of the private static ratio.

- [ ] **Step 4: Run the controller tests and verify GREEN**

Run: `flutter test test/group_riding/google_group_overlay_controller_test.dart`

Expected: PASS.

- [ ] **Step 5: Add a failing Android Auto projection test**

Record ratios in `_FakeMarkerMap`. Add `registers Android Auto rider images at the car-specific pixel ratio`, attach the projection with a remote marker, and assert `[3.0]`; detach, reattach, and assert the next registration also uses `3.0`.

- [ ] **Step 6: Run the projection test and verify RED**

Run: `flutter test test/ride_alerts/android_auto_ride_projection_test.dart`

Expected: FAIL with the recorded ratio `[2.0]`.

- [ ] **Step 7: Set the Android Auto ratio**

Add `static const _markerImagePixelRatio = 3.0` to `AndroidAutoRideProjection` and pass it to every overlay it creates.

- [ ] **Step 8: Run focused and affected verification**

Run:

```powershell
flutter test test/group_riding/google_group_overlay_controller_test.dart test/ride_alerts/android_auto_ride_projection_test.dart test/group_riding/rider_marker_renderer_test.dart
flutter analyze lib/features/group_riding/presentation/google_group_overlay_controller.dart lib/features/ride_alerts/infrastructure/android_auto_ride_projection.dart test/group_riding/google_group_overlay_controller_test.dart test/ride_alerts/android_auto_ride_projection_test.dart
dart format --output=none --set-exit-if-changed lib/features/group_riding/presentation/google_group_overlay_controller.dart lib/features/ride_alerts/infrastructure/android_auto_ride_projection.dart test/group_riding/google_group_overlay_controller_test.dart test/ride_alerts/android_auto_ride_projection_test.dart
```

Expected: all tests pass, analysis reports no issues, and format reports no changes.

- [ ] **Step 9: DHU visual validation**

Build/install the existing isolated debug configuration, run phone and DHU at comparable zoom, and confirm the car marker visually matches the phone marker while label, freshness, and SOS styling remain legible. If calibration is required, change only the Android Auto constant, rerun Step 8, and repeat the DHU comparison.

Expected: phone marker unchanged and Android Auto marker approximately the same visual footprint.

- [ ] **Step 10: Record evidence without committing**

Update RG-043 status/evidence and the Android Auto ledger. Do not commit or push without separate authorization.
