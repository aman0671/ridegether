# RideGether V2 Stage 4 — Leader Route Changes, Deep Links, and Release Hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Complete V2 with leader-controlled active route replacement, route-version propagation/recovery, website-to-app deep links, abuse/privacy hardening, and cross-platform road/release validation.

**Architecture:** Active route changes are immutable new `ride_routes` versions created server-side by leader-only actions and announced via private realtime. The Netlify website becomes a universal/app-link landing surface while retaining browser fallback. Production launch adds bot-abuse protection, key restrictions, quotas, privacy copy, and device/road validation.

**Tech Stack:** Flutter, Supabase Edge Functions/Postgres/Realtime, Google Routes API, Android App Links, iOS Universal Links, existing Netlify static site.

**Spec:** `docs/superpowers/specs/2026-09-13-ridegether-v2-design.md`

## Global Constraints

- Only leader may change canonical route or end the ride.
- Route changes always create a new immutable version.
- Reconnecting riders fetch current state/version before resuming.
- Leader disconnect does not stop already-downloaded navigation.
- Browser site does not attempt full V2 navigation.
- Anonymous-signup abuse protection is enabled before public launch.

---

### Task 1: Add leader-only active route replacement API

**Files:**
- Modify: `supabase/functions/ride-api/index.ts`
- Test: `supabase/functions/ride-api/active_route_change_test.ts`

**Interfaces:**
- Produces actions `active_route_options` and `change_route`.

- [ ] Test rider receives `leader_only` for both actions.
- [ ] `active_route_options` computes alternatives from leader's current/latest location to current or replacement destination.
- [ ] `change_route` inserts next immutable `ride_routes.version`, atomically updates `rides.active_route_version`, and returns the new route.
- [ ] Broadcast a persisted route-change system event only after DB update succeeds.
- [ ] Do not mutate prior `ride_routes` rows.
- [ ] Commit after tests pass.

### Task 2: Apply route-version changes while navigation is active

**Files:**
- Create: `lib/features/rides/application/route_version_controller.dart`
- Modify: `lib/features/navigation/application/navigation_session_controller.dart`
- Modify: `lib/features/realtime/data/realtime_ride_channel.dart`
- Test: `test/rides/route_version_controller_test.dart`

**Interfaces:**
- Input: realtime `route_changed(version)` and state responses.
- Output: exactly-once activation of newer version.

- [ ] Test duplicate version event is ignored.
- [ ] Test skipped versions trigger a fresh `state` fetch and latest route load.
- [ ] Test reconnect with stale local version fetches latest route before resuming state publishing.
- [ ] When new route arrives, stop current guidance, load new route token, and restart guidance without leaving the live screen.
- [ ] Commit.

### Task 3: Build leader Change Group Route UI

**Files:**
- Create: `lib/features/rides/presentation/change_group_route_sheet.dart`
- Modify: `lib/features/navigation/presentation/live_navigation_screen.dart`
- Test: `test/rides/change_group_route_sheet_test.dart`

- [ ] Only leader sees `Change Group Route`.
- [ ] Sheet allows keeping destination or selecting a new destination through the existing place-search flow.
- [ ] Show alternatives and require explicit confirmation `Use this route for everyone`.
- [ ] After server success, wait for route-version controller to activate the new route; do not locally fake the version.
- [ ] Commit.

### Task 4: Configure Android App Links and iOS Universal Links

**Files:**
- Modify: `android/app/src/main/AndroidManifest.xml`
- Modify: `ios/Runner/Runner.entitlements`
- Modify: `lib/core/navigation/app_router.dart`
- Test: `test/navigation/deep_link_test.dart`

**Interfaces:**
- URL: `https://ridegether.netlify.app/ride/:code`.

- [ ] Add Android verified HTTPS intent filter for host `ridegether.netlify.app` path prefix `/ride/`.
- [ ] Add iOS associated domain `applinks:ridegether.netlify.app`.
- [ ] Parse incoming path and route to Join flow with ride code prefilled.
- [ ] If the ride is active, normal join logic proceeds directly to live navigation.
- [ ] Commit.

### Task 5: Update Netlify landing site for app links and fallback

**Files:**
- Modify web deployment package: `index.html`, `app.js`, `_headers`
- Create: `.well-known/assetlinks.json`
- Create: `.well-known/apple-app-site-association`
- Test: local static-server link checks

**Interfaces:**
- `/ride/ABCD-1234` provides ride preview and app-open/install path.

- [ ] Serve Android Digital Asset Links with package `app.ridegether.mobile` and release signing SHA-256.
- [ ] Serve Apple association file with the final Apple Team ID and bundle `app.ridegether.mobile` once the developer account supplies that Team ID; until then, keep deep-link production deployment blocked rather than publishing an invalid file.
- [ ] Preserve a browser fallback showing ride name/destination/status and clear `Open RideGether` guidance.
- [ ] Ensure active/ended preview errors show human language.
- [ ] Deploy to the existing `ridegether` Netlify project, not a new random project.
- [ ] Verify the URL printed by the test-ride creation flow, for example `https://ridegether.netlify.app/ride/ABCD-1234` opens app on installed test devices after association caches refresh.

### Task 6: Add abuse, key, quota, and privacy hardening

**Files:**
- Modify: `privacy.html`
- Modify: `terms.html`
- Create: `docs/release/security-checklist.md`

- [ ] Enable CAPTCHA/Turnstile for anonymous Supabase sign-ins and validate anonymous auth still works on Android/iOS.
- [ ] Confirm Android and iOS Google keys have application restrictions and API restrictions only for required native SDKs.
- [ ] Confirm server Google key is stored only as Supabase secret and restricted to Places API (New) + Routes API with conservative quota limits.
- [ ] Confirm Supabase service-role/secret keys do not exist in Flutter source, Dart defines, web assets, or git history.
- [ ] Confirm private Realtime authorization denies a non-member test account.
- [ ] Update privacy copy to state that high-frequency ride locations are ephemeral, latest location is retained only during an active ride, and latest snapshots are cleared at ride end.
- [ ] Commit.

### Task 7: Battery/background and ride-end behavior validation

**Files:**
- Create: `docs/testing/stage-4-background-battery-checklist.md`

- [ ] Android: background app during active navigation and confirm permitted navigation/location continuation.
- [ ] iPhone: background/lock device and confirm behavior under granted background location permission.
- [ ] Force-stop/kill tests are documented separately from ordinary backgrounding because OS behavior differs.
- [ ] Verify leader temporary network loss does not stop other riders' already-loaded navigation.
- [ ] Verify only leader can end ride.
- [ ] Verify ride end stops live publisher, disconnects realtime, stops guidance, and clears latest-location rows.
- [ ] Record battery consumption for a minimum 60-minute controlled route on both platforms.

### Task 8: Full acceptance and road test matrix

**Files:**
- Create: `docs/testing/v2-acceptance-matrix.md`

- [ ] Android leader + Android rider.
- [ ] iPhone leader + iPhone rider.
- [ ] Mixed Android/iPhone group.
- [ ] Rider joins before start.
- [ ] Rider joins after start and enters navigation directly.
- [ ] Rider intentionally misses turn and rejoins canonical route.
- [ ] Leader intentionally misses turn and is guided back.
- [ ] Leader changes group route and all connected riders update.
- [ ] Rider disconnects during route change and receives latest version on reconnect.
- [ ] Left-behind alert persists/hysteresis behavior is road-tested.
- [ ] Regroup and SOS delivery are road-tested.
- [ ] End ride clears live state.
- [ ] Non-member cannot receive private live channel data.
- [ ] No raw SDK/Edge Function message appears in user UI.
- [ ] Run `flutter analyze`, `flutter test`, Edge Function tests, and security advisors; record outputs in the matrix.

### Task 9: Release-candidate freeze

**Files:**
- Create: `docs/release/v2-release-candidate.md`

- [ ] Record exact Flutter/Dart/package versions from lockfile.
- [ ] Record Android versionCode/versionName and iOS build/version.
- [ ] Record enabled Google APIs/SDKs and quota settings.
- [ ] Record Supabase migration/function versions.
- [ ] Record known limitations: Beta Flutter Navigation plugin, OS background limits, dynamic route variation, no backup leader.
- [ ] Tag the tested commit as `v2.0.0-rc1` only after all acceptance rows pass.

## Stage 4 Exit Criteria

The leader can deliberately replace the active group route and all riders converge on the new version, shared web links open the native app when installed, the fallback site remains useful, production access/privacy controls are enabled, and the full Android/iOS road-test matrix passes before release.
