# RideGether V2 — Delivery roadmap

The live Supabase backend, Android navigation, dynamic route selection, and
remote-rider markers are running on the Galaxy tablet and Android phone. See
[android-live-progress.md](android-live-progress.md) for current build evidence.

Work proceeds in the following order. Cost optimization is outside this delivery
sequence and remains documented only in [operating-costs.md](operating-costs.md).

## Step 1 — Add SOS and Message/Break (implemented; device validation pending)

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

## Step 2 — Make rider images smaller (implemented; device validation pending)

[The smaller rider markers plan](superpowers/plans/2026-09-19-smaller-rider-markers.md)
is implemented in build 18.

- Register the 96 x 122 high-resolution rider bitmap at 2x so it displays at
  48 x 61 logical pixels, close to Google Maps' compact marker footprint.
- Scale photos, initials, names, borders, freshness styling, and SOS styling
  together.
- Keep SOS inside the same footprint instead of enlarging the marker.
- Confirm readability and route visibility on both Android devices.

## Step 3 — Add the opening experience and new logo

Design the launch experience after receiving the final quotes from the user.

- Replace the current visual identity with the approved RideGether logo.
- Produce Android adaptive, foreground, background, monochrome, launcher, and
  in-app logo assets from one source design.
- Keep the native Android splash fast, then show a short Flutter logo animation
  and one supplied quote on a cold app launch.
- Avoid delaying navigation recovery when the app returns from the background.
- Respect reduced-motion accessibility settings and provide a static fallback.
- Test portrait/landscape, phone/tablet, light/dark appearance, and cold/warm
  launch behavior.

Inputs still needed for this step:

- the exact quote text and preferred order or randomization;
- any logo concept, colors, symbol, or reference the user wants retained.

## Step 4 — Publish Android in Google Play

- Finish two-device resilience, SOS/message, notification, lock/unlock, network
  loss, leave/end/logout, and long-session testing.
- Add closed-app SOS delivery before making that reliability claim publicly.
- Create a private upload keystore, configure release signing, and register the
  release SHA-1/SHA-256 with the restricted Google Android key.
- Produce and verify a release Android App Bundle (`.aab`).
- Prepare the privacy policy, Data safety declaration, permission explanations,
  screenshots, feature graphic, icon, store description, support details, and
  release notes.
- Run Play internal/closed testing and satisfy the Play Console requirements in
  effect when this step begins.
- Promote the tested build to production only after crash-free device evidence
  and backend production configuration are complete.

## Step 5 — Build and release iOS

- Use macOS, Xcode, and an Apple Developer account for signing and distribution.
- Configure the iOS bundle identifier, Google Navigation/Maps key restrictions,
  location permissions, background modes, notification permissions, and APNs.
- Port and test route selection, navigation, live rider markers, SOS, group
  messages, launch animation, logo, and lifecycle recovery.
- Test one iPhone pair and a mixed Android/iPhone ride.
- Prepare App Store privacy disclosures, screenshots, TestFlight testing, and
  App Store submission.

## Deferred beyond these five steps

- Route-progress left-behind alerts and Regroup behavior.
- Leader route changes during an active ride.
- Deep links and richer web landing integration.
- Voice chat, message attachments, reactions, and conversation threads.
- Automatic emergency-service calling or automatic group diversion.
- Operating-cost optimization.
