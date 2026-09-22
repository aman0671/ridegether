# RideGether pre-Play release readiness design

Status: **draft for owner review**

Date: 2026-09-22

## 1. Purpose

This design defines the final functional work before RideGether enters Google
Play release preparation. It covers six product improvements:

1. allow a full-screen touch to skip the opening video;
2. improve the Waiting Room with leader-only route reselection, every rider's
   name, and road distance/ETA to the ride origin;
3. make navigation mute state reliable across the phone, navigation restarts,
   process recreation, and Android Auto;
4. handle missing, disabled, and temporarily lost GPS without leaving the user
   stuck or ending the group ride;
5. add an explicit Waiting Room copy-code action;
6. bias origin and destination autocomplete toward the user's actual current
   location without restricting results to a fixed country.

Google Play publication is the next project after these changes pass release
validation. Section 11 defines its entry gates, but signing, closed-app push,
store declarations, listing assets, testing tracks, and production rollout will
receive their own implementation plan because they are operationally separate
from the six app changes above.

Tablet visual review remains deferred by owner decision. These changes must not
break the existing responsive layout or functional tablet support.

## 2. Existing behavior to preserve

- The approved intro MP4, logo, timing, and muted playback remain unchanged.
- Create/join, current-location origin, Places sessions, route alternatives,
  Car/Motorcycle modes, map route selection, route tokens, and turn-by-turn
  guidance retain their current semantics.
- Only the leader can choose or replace the group route.
- No route may be changed after the ride starts as part of this work.
- Navigation mute affects Google navigation prompts only. Message sounds and
  unacknowledged SOS audio remain independent and audible under their existing
  rules.
- The current route-polyline and rider-marker colors remain unchanged.
- Existing live rider, Message/Break, SOS, acknowledgement, offline
  acknowledgement, join-code, and Android Auto behavior remain intact.
- Google keys remain outside source control. The Android key stays in
  `android/app/secrets.properties`; the web-services key remains in the Supabase
  secret `GOOGLE_WEB_SERVICES_API_KEY`.
- The Ember Route visual theme remains the source of UI styling.

## 3. Opening video skip

### User behavior

- Any single touch anywhere on the opening surface immediately completes the
  opening experience and reveals Home.
- There is no visible "Tap to skip" label, button, icon, countdown, or hint.
- The gesture is available while the video is loading, while it is playing, and
  while the static fallback is shown.
- A touch and the natural video-completion callback may happen at nearly the
  same time; Home must still be revealed exactly once.
- The existing reduced-motion and failed-video fallback durations remain
  unchanged when the user does not touch the screen.

### Implementation boundary

`OpeningExperience` remains the single owner of completion. Its existing
idempotent `_complete` path handles both playback completion and the new
full-surface gesture. The surface retains its current semantic description and
exposes a semantic tap action without adding visible copy.

## 4. Waiting Room

### 4.1 Route reselection

- A leader whose ride is still in `waiting` state sees **Choose another route**
  near **Start Ride**.
- Members never see or receive this action.
- The action returns to the existing map-based Route Choice screen for the same
  ride.
- The current selected route remains authoritative while the leader first opens
  and reviews alternatives. Confirming another route replaces it.
- Leaving Route Choice before changing travel mode or confirming another route
  keeps the prior route. Changing Car/Motorcycle mode retains the existing
  behavior of clearing the incompatible route, so the leader must select a route
  in the new mode before **Start Ride** becomes available.
- Once the ride is active, this action is absent. Active group rerouting is not
  included in this project.

### 4.2 Rider arrival list

Every ride member, including the leader, appears in the Waiting Room. Each row
shows the existing display name and one of these arrival states:

- `4.2 km • 11 min to start`
- `At the start point`
- `Locating…`
- `Location unavailable`
- `Distance temporarily unavailable`

The distance and ETA are for the fastest road route from that rider's latest
accepted location to the ride origin. They use the ride's current travel mode:
`TWO_WHEELER` for Motorcycle and `DRIVE` for Car. They are not straight-line
distances and are not distances to the leader.

Location or Routes failure never blocks **Start Ride**. Names remain visible
even when arrival information is unavailable.

### 4.3 Waiting Room location acquisition

A focused `WaitingRoomLocationTracker` owns foreground location acquisition on
this screen:

- it requests the foreground permission needed by the existing app;
- it obtains one high-accuracy position on entry, with the existing 15-second
  timeout behavior;
- after the first fix, it observes movement using a 50-metre distance filter;
- it publishes immediately for the first valid fix, then no more than once per
  30 seconds;
- it pauses with the app and obtains a fresh fix on resume;
- it stops before the active navigation screen starts and on screen disposal;
- it never starts a Navigation SDK session and never publishes to the live
  Realtime navigation channel.

Permission denied, permission permanently denied, disabled device location, and
GPS timeout are represented as explicit nonfatal row/screen states. Permission
is not requested in a loop.

### 4.4 Shared backend calculation

Every phone must not calculate every rider's route independently. A new
authenticated Edge Function action, `waiting_location`, performs one shared
calculation when a member supplies a valid Waiting Room location.

The action:

1. validates `rideId`, coordinates, accuracy, and timestamp;
2. verifies that the caller is a member of that ride;
3. verifies the ride is still waiting;
4. reads the ride origin and current travel mode;
5. recognizes a rider within 75 metres geodesically as `At the start point`
   with distance and duration zero;
6. otherwise requests one fastest traffic-aware Routes summary from the rider
   location to the origin using the current ride travel mode;
7. stores the accepted coordinates and shared arrival result;
8. returns the saved result to the caller.

The server reuses a cached arrival result when it was calculated less than 60
seconds ago, the rider has moved less than 100 metres, and the ride travel mode
has not changed. This is defensive request control rather than a user-visible
cost feature. A Routes failure still saves the valid position and leaves the
arrival distance empty so later updates can recover.

All clients receive the stored result through the existing authoritative ride
state refresh. No new public endpoint and no client-side Google web-services key
are introduced.

### 4.5 Data model

The existing `public.last_locations` row remains the latest location per
ride/member. A migration adds nullable fields:

- `distance_to_origin_m integer`
- `duration_to_origin_s integer`
- `arrival_computed_at timestamptz`
- `arrival_travel_mode text`

Constraints reject negative distance/duration and travel modes other than
`TWO_WHEELER` or `DRIVE`. Existing RLS remains enabled. The Edge Function's
membership checks remain mandatory even though its server client can write the
row.

`RideLocationSnapshot` gains matching optional values. Active-navigation
location writes do not consume these arrival values, and Waiting Room UI ignores
arrival results calculated for a different travel mode.

### 4.6 Copy code

- The existing selectable join code remains visible.
- An explicit **Copy code** action copies the exact code to the system
  clipboard.
- Success shows `Join code copied` in a SnackBar.
- Clipboard failure shows a nonfatal error and leaves the code selectable.
- The active-navigation Code dialog and its existing Copy action remain
  unchanged.

## 5. Navigation audio reliability

### 5.1 Source of truth

RideGether owns one persistent device preference,
`navigationAudioMuted: bool`, defaulting to `false`. A small
`NavigationAudioPreferenceStore` abstracts persistence so widget and controller
tests do not depend on platform storage. The Android implementation uses the
Flutter `shared_preferences` plugin; this dependency must be pinned and its
lockfile committed.

The stored value is loaded before enabling the phone or Android Auto mute
control. It is then applied explicitly to every newly initialized Navigation
SDK session. RideGether does not infer state from Google's last persisted value,
because the Flutter SDK exposes a setter but no corresponding getter.

### 5.2 State transitions

- Phone and Android Auto invoke the same toggle operation.
- The operation serializes concurrent taps.
- It first applies the requested state to the current Navigation SDK session.
- On success, it updates phone UI, Android Auto UI, and persistent storage.
- On SDK failure, the visible and stored state remain unchanged and a clear
  retryable message is shown.
- On storage failure after an SDK success, the current session remains in the
  requested state; the user is told that the setting may reset when the app
  restarts.
- The current value is reapplied after initialization retry, guidance restart,
  canonical-route resume, and rejoin-route guidance start.
- App background/foreground transitions do not alter the value.

Message notification sound and SOS alarm ownership remain in the native ride
alert service and are never controlled by this preference.

## 6. GPS resilience

### 6.1 Signal model

The Navigation SDK 7.9 GPS-availability-change listener is exposed behind an
optional RideGether interface so tests and non-Android implementations remain
isolated from the experimental Google type. The app-level signal has three
states:

- `unknown` while a session begins;
- `available` when GPS/sensors are valid for navigation;
- `lost` after the SDK reports that navigation-grade location has been lost.

The Google service registers the listener after session initialization and
cancels it during disposal. If the experimental listener cannot be registered,
navigation continues using Google's built-in Searching for GPS treatment and an
internal diagnostic is recorded; listener failure is not a navigation failure.

### 6.2 User behavior

- Before the first valid location, the existing navigation surface remains
  visible with `Searching for GPS…` rather than appearing frozen.
- If Android location services are disabled, the message is
  `Device location is off` and offers **Open location settings**.
- If services are enabled but navigation-grade GPS is lost, a nonblocking banner
  says `Searching for GPS. Navigation will recover automatically.`
- A temporary signal loss does not clear the route, stop guidance, leave/end the
  ride, disconnect Realtime, or disable Message/SOS.
- No new live location is published while no valid sample exists. Existing rider
  freshness handling naturally marks that rider stale.
- The warning disappears automatically on the first recovered availability or
  valid location event.
- Permission-denied and permanently-denied behavior retains the existing retry
  and app-settings actions.

The app does not restart the Navigation SDK merely because a rider enters a
tunnel, underground car park, or urban canyon.

## 7. Location-aware Places autocomplete

### 7.1 Ranking behavior

Origin and destination autocomplete use the user's current device location as
a soft bias. No country is hardcoded and no country restriction is applied.
Nearby places should rank more highly for short input, while a sufficiently
specific query can still return a distant or international destination.

The Create Ride screen performs one nonblocking best-effort current-location
lookup when it opens:

- success supplies the bias for both autocomplete fields for that screen
  session;
- tapping **Use current location** refreshes the same bias with the resulting
  fix;
- denial, disabled services, timeout, or lookup failure does not block typing
  and is not repeatedly prompted;
- an autocomplete failure remains separately retryable from a location-bias
  failure.

### 7.2 Request contract

`RideApi.searchPlaces` adds optional `biasLatitude` and `biasLongitude` values.
They must be both present or both absent. The Edge Function validates them as
finite geographic coordinates and forwards, when present:

```json
{
  "locationBias": {
    "circle": {
      "center": { "latitude": 0.0, "longitude": 0.0 },
      "radius": 50000.0
    }
  }
}
```

The 50 km circle is a ranking influence only. The request does not send
`includedRegionCodes` or `locationRestriction`. Existing session-token behavior
is unchanged, and Place Details continues using the same token that concluded
the autocomplete session.

If no valid bias is available, the server omits `locationBias` and the request
continues to work with Google's fallback ranking.

## 8. Failure handling

- Every new asynchronous operation is idempotent or guarded against overlap.
- Disposing a screen prevents late location, route, audio, or clipboard results
  from mutating UI.
- A Waiting Room route-summary failure affects only that rider's arrival label.
- A Waiting Room location failure affects only that rider's location label.
- An autocomplete-bias failure never becomes a place-search failure.
- A GPS-listener failure never becomes a navigation-session failure.
- A mute failure never mutes Message/SOS or changes their native service state.
- Backend error codes remain specific enough for tests and diagnostics; new
  failures are not collapsed into generic API-key or network messages.

## 9. Security and privacy

- Waiting Room location writes require authenticated ride membership and a
  waiting ride.
- A member can update only their own member location.
- Arrival calculations expose data only through the ride state already limited
  to current ride members.
- Input coordinates and timestamps are validated on the server; client checks
  are usability checks, not authorization.
- No service-role key or Google web-services key reaches the Android app.
- Location collection stops when the member leaves the Waiting Room for Route
  Choice, Home, or live navigation, and when the app is not actively using the
  relevant screen.
- Store privacy disclosures must describe foreground location use for nearby
  search, Waiting Room arrival status, shared ride tracking, navigation, and SOS.

## 10. Verification and acceptance

### 10.1 Automated

- Opening widget tests cover tap while loading, tap during playback, fallback
  tap, duplicate completion, and natural completion.
- Waiting Room widget/controller tests cover leader/member controls, prior-route
  preservation, every rider row state, copy success/failure, permission/GPS
  failures, disposal, and transition to live navigation.
- Edge Function contract tests cover membership, waiting-only writes, coordinate
  validation, zero-distance arrival, Car/Motorcycle modes, cache reuse,
  travel-mode invalidation, Routes failure, and serialization.
- Navigation tests cover persisted mute load, initial explicit application,
  phone/Android Auto toggles, concurrent taps, session retry, rejoin/canonical
  restart, SDK failure, and storage failure.
- GPS tests cover unknown/lost/recovered, disabled location services, listener
  registration failure, and no guidance stop on temporary loss.
- Places tests assert an exact optional `locationBias` request, absent bias
  fallback, partial coordinate rejection, and continued session-token use.
- `flutter analyze`, full `flutter test`, Deno Edge Function tests, native Android
  unit tests, release lint, and `git diff --check` must pass.
- Release artifacts continue to use
  `ridegether_v2/scripts/build-android.ps1 -Mode release`.

All feature and fix implementation follows test-driven development: a focused
test must fail for the expected missing behavior before production code is
changed.

### 10.2 Two-phone manual pass

Use a leader and a member phone to verify:

1. cold intro completes naturally and a second cold launch can be skipped by an
   unlabeled full-screen touch;
2. short origin/destination queries rank nearby results, while a specific remote
   query remains selectable;
3. both riders appear in Waiting Room with names and independently updated road
   distance/ETA to the origin;
4. unavailable location on one phone does not block Start Ride;
5. Copy code pastes the exact value;
6. only the leader can review and replace the route; leaving without changing
   mode or confirming a replacement preserves the old route;
7. Motorcycle and Car arrival estimates and final selected routes use the
   selected mode;
8. navigation mute survives background/resume, SDK retry, rejoin, process
   recreation, and Android Auto connect/disconnect, while Message and SOS sounds
   remain audible;
9. disabled location, initial GPS search, temporary GPS loss, and recovery show
   the expected nonfatal states;
10. rider markers, join code, Message/Break, SOS/acknowledgement, leave, and end
    ride have no regressions.

## 11. Google Play project entry gates

Google Play work begins only after Section 10 passes and the live Supabase
migration/function are deployed and smoke-tested. The publishing project must
then cover:

- reliable closed-app/locked-device SOS delivery before making a reliability
  claim in the listing;
- a private upload keystore, non-debug release signing, Play App Signing, and
  secure key backup;
- registration of Play app-signing certificate fingerprints with the restricted
  Android Google API key;
- explicit target API 36 verification for submissions after 2026-08-31;
- a signed Android App Bundle and Play pre-launch report review;
- privacy policy, Data safety, foreground/background location declarations,
  notification/foreground-service declarations, Android Auto declarations,
  content rating, target audience, support contact, and account/developer
  verification;
- approved icon, screenshots, feature graphic, short/full description, and
  release notes;
- internal testing, any mandatory closed-testing period for the account, staged
  production release, and post-release crash/ANR monitoring.

Publishing to production is an external, consequential action. The build and
Play Console draft should be completed first; production rollout requires the
owner's explicit final approval after reviewing the concrete release candidate
and listing.

## 12. Out of scope

- Active-ride route changes or group rerouting initiated by the leader.
- Light theme or further Ember Route redesign.
- Route-polyline or rider-marker recoloring.
- Tablet-specific visual redesign.
- iOS implementation or App Store publication.
- Cost-optimization work beyond request deduplication needed for correct shared
  Waiting Room arrival results.
- Automatic emergency-service calling.
