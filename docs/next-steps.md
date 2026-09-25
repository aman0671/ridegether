# RideGether V2 — Delivery roadmap

The authoritative forward plan after production-hardening Phase 20 is
[`2026-09-24-android-release-ios-roadmap.md`](superpowers/plans/2026-09-24-android-release-ios-roadmap.md).
It separates the remaining Play Console gates, trusted motorcycle Android Auto
validation, the iOS phone build, App Store work, and later CarPlay approval.
Do not repeat completed Android implementation from the historical sequence
below.

The live Supabase backend, Android navigation, dynamic route selection, and
remote-rider markers are running on the Galaxy tablet and Android phone. See
[android-live-progress.md](android-live-progress.md) for current build evidence.

Work proceeds in the following order. Cost optimization is outside this delivery
sequence and remains documented only in [operating-costs.md](operating-costs.md).

## Current validation — Motorcycle and Car routing

Build 20 implements the approved route-mode flow.

- New rides default to Motorcycle.
- The route map offers Motorcycle and Car before the leader chooses a route.
- Switching mode persists the ride mode, clears the earlier selection, and
  asks Google for however many alternatives are available for that mode.
- The chosen mode is used by initial and rejoin turn-by-turn guidance.
- All riders see the traffic-rules notice once when navigation starts.
- Validate mode switching, route geometry, route selection, leader start, late
  join, and rejoin guidance on the phone and tablet.

## Delivered — Android Auto navigation, messages, SOS, and rider markers (device validation pending)

Google's Navigation SDK Android Auto integration is currently a Preview
feature and requires a native car app service in addition to the Flutter UI.
The implementation in [the Android Auto and ride-alerts plan](superpowers/plans/2026-09-21-android-auto-ride-alerts.md)
is complete.

- The car app is discoverable, shares one navigation session with the phone,
  and exposes only four driver-safe actions: SOS, Message, Mute navigation,
  and End navigation.
- SOS opens a two-step confirmation, then creates the same backend SOS event
  as the phone. Message opens the existing presets plus a Custom option that
  uses Android Auto's own voice-reply prompt (no keyboard while driving).
- Incoming SOS and messages appear as in-context car alerts with sender,
  distance/ETA, Acknowledge, and Show rider, matching the phone's own alerts.
- Remote rider markers are projected onto the car map using the same compact
  renderer as the phone, excluding the driver's own vehicle.
- End navigation stops guidance for the current rider only; it never ends the
  group ride, which remains a phone-only action.
- See [docs/android-auto-test-checklist.md](android-auto-test-checklist.md)
  for the full automated-verification results and the remaining Supabase
  deployment, two-device, and DHU validation steps.

## Step 2 — Apply the RideGether visual theme

- Derive color, type, shape, surface, icon, and motion tokens from the approved
  dark blue, white, and orange opening artwork.
- Apply the theme from Create/Join through route choice, waiting room,
  navigation, SOS, messages, and dialogs.
- Preserve map contrast, accessibility, landscape/tablet layouts, and large
  touch targets.

## Delivered — SOS and Message/Break (device validation pending)

The first implementation of [the SOS and group messages plan](superpowers/plans/2026-09-19-sos-group-messaging.md)
is complete in build 18.

- Add an always-visible SOS action with a two-second press-and-hold.
- Deliver SOS to every active rider with sender, latest available location,
  acknowledge, resolve, map focus, and remote-marker emphasis.
- Add one Message composer with break presets, general presets, and custom text
  limited to 120 characters.
- Persist events in `ride_events` and broadcast changes on the existing private
  ride channel so reconnecting riders recover missed events.
- Foreground banners, vibration, and alert sound are implemented for riders who
  have the active ride open. Reliable killed-app and locked-device delivery
  still requires push notifications before Play Store release.
- In Supabase Realtime Settings, turn **Allow public access** off before calling
  the private event channel production-ready.
- Validate the complete flow in both directions on the phone and tablet.

## Delivered — Smaller rider images (device validation pending)

[The smaller rider markers plan](superpowers/plans/2026-09-19-smaller-rider-markers.md)
is implemented in build 18.

- Register the 96 x 122 high-resolution rider bitmap at 2x so it displays at
  48 x 61 logical pixels, close to Google Maps' compact marker footprint.
- Scale photos, initials, names, borders, freshness styling, and SOS styling
  together.
- Keep SOS inside the same footprint instead of enlarging the marker.
- Confirm readability and route visibility on both Android devices.

## Delivered — Opening experience and new logo (device validation pending)

Build 19 uses the approved six-second portrait MP4 unchanged as the cold-launch
opening experience.

- The video plays once on a fresh process start and is not replayed when the app
  returns from the background.
- A saved Navigation SDK crash diagnostic takes priority over the opening video.
- Reduced-motion mode and video initialization failure use the approved final
  logo frame as a short static fallback.
- The Android launcher icon uses the same approved logo, wordmark, and tagline.
- The video is muted in the app; its picture, timing, colors, and animation are
  otherwise unchanged.
- Validate cold/warm launch, portrait/landscape, phone/tablet, and the installed
  launcher icon on physical devices.

## Play compliance checkpoint — implementation complete, operator gates pending

Tasks 1-7 have published code/site-source commits and passing local tests. The
operator worksheet is
[play-console-1.0.0+21-compliance-worksheet.md](play-console-1.0.0+21-compliance-worksheet.md).

- Implemented: account identity linking, restrained home prompt, Account screen
  and deletion API/UI, background-location disclosure, and local privacy and
  deletion-request pages.
- Website source is reviewable locally but has not been deployed. The root
  continues query-based sharing through `/?ride=<CODE>`; `/ride/:code` remains
  unsupported and no rewrite was added.
- Pending separately: Netlify preview and production deployment; Play privacy
  URL entry; account-deletion URL entry; Data Safety audit/submission; Background
  Location declaration; demonstration video (30 seconds maximum target); tester
  access; Play review.
- Task 5 live browser opening and non-production deletion tests remain pending.
  No production account deletion or site deployment has occurred.
- Android Auto templates remain unchanged. Keep template changes blocked until a
  Play-installed vehicle test. iOS CI remains proposal-only and CarPlay deferred.

## Step 3 — Publish Android in Google Play

The pre-Play product improvements are implemented: the opening video is
skippable by touching anywhere, Waiting Room route/code controls follow rider
roles, autocomplete receives a soft bias from the rider's current location,
every new ride starts with navigation audio muted, and temporary GPS loss has a
nonfatal recovery banner. See
[pre-play-release-test-checklist.md](pre-play-release-test-checklist.md) for the
automated results, APK hashes, and remaining two-device evidence.

- Finish two-device resilience, SOS/message, notification, lock/unlock, network
  loss, leave/end/logout, and long-session testing.
- Add closed-app SOS delivery before making that reliability claim publicly.
- Create a private upload keystore, configure release signing, and register the
  release SHA-1/SHA-256 with the restricted Google Android key.
- Produce and verify a release Android App Bundle (`.aab`).
- Deploy the reviewed privacy/account-deletion site and enter its URLs, complete
  the Data safety declaration and background-location permission evidence, then
  prepare screenshots, feature graphic, icon, store description, support details,
  and release notes.
- Run Play internal/closed testing and satisfy the Play Console requirements in
  effect when this step begins.
- Promote the tested build to production only after crash-free device evidence
  and backend production configuration are complete.

## Step 4 — Build and release iOS

- Use macOS, Xcode, and an Apple Developer account for signing and distribution.
- Configure the iOS bundle identifier, Google Navigation/Maps key restrictions,
  location permissions, background modes, notification permissions, and APNs.
- Port and test route selection, navigation, live rider markers, SOS, group
  messages, launch animation, logo, and lifecycle recovery.
- Test one iPhone pair and a mixed Android/iPhone ride.
- Prepare App Store privacy disclosures, screenshots, TestFlight testing, and
  App Store submission.

## Deferred

- Route-progress left-behind alerts and Regroup behavior.
- Leader route changes during an active ride.
- Deep links and richer web landing integration.
- Voice chat, message attachments, reactions, and conversation threads.
- Automatic emergency-service calling or automatic group diversion.
- Operating-cost optimization.
