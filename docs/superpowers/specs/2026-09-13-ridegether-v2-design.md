# RideGether V2 — Product and Technical Design

**Date:** 2026-09-13  
**Status:** Approved design, awaiting implementation-plan review  
**Scope:** Native Android + iOS riding experience, with the existing website retained as the share/join landing surface.

## 1. Product intent

RideGether V2 is a group-ride navigation application in which one leader chooses the group route and every rider navigates that same route. The app combines Google turn-by-turn navigation with private, live group location sharing, late joining, route-aware left-behind detection, regroup requests, SOS events, and leader-controlled route changes.

The mobile app is the primary riding experience. The existing RideGether website remains useful as a public landing page for shared ride links and as a fallback when the mobile app is not installed.

### Core principles

1. **One leader, one canonical route.** The leader selects the route and that route remains authoritative until the leader explicitly changes it.
2. **Navigation first.** The live riding screen should feel like a navigation app, not a social dashboard.
3. **Late joining is supported.** A rider may join before or after the ride starts.
4. **Group state is private.** Only current ride members may receive live rider locations or group events.
5. **No permanent GPS trail by default.** High-frequency location is ephemeral; only the latest recoverable location is stored.
6. **Human-controlled safety actions.** Left-behind detection is automatic, while Regroup and SOS are explicit user actions.

## 2. Platform and technology choices

### Mobile application

- Flutter, one codebase for Android and iOS.
- Google Navigation for Flutter (`google_navigation_flutter`) for embedded turn-by-turn navigation.
- Supabase Flutter client for Auth and Realtime.
- Existing Supabase project remains the application backend.
- Existing Netlify site remains the web landing/share surface.

### Supported operating systems

The implementation baseline will follow the current Google Navigation for Flutter requirements:

- Android API 24 or newer.
- iOS 16.0 or newer.
- Flutter 3.44+ for the current plugin line.

The Google Navigation Flutter package is currently pre-1.0/Beta. All plugin-specific calls must therefore be isolated behind a RideGether `NavigationService` interface so plugin API changes do not spread through product logic.

## 3. High-level architecture

```text
                    ┌─────────────────────────┐
                    │ ridegether.netlify.app  │
                    │ share / join landing    │
                    └────────────┬────────────┘
                                 │ app/deep link
                                 ▼
┌─────────────────────────────────────────────────────────────┐
│                  RideGether Flutter App                     │
│                                                             │
│  ┌─────────────────────────┐  ┌──────────────────────────┐  │
│  │ NavigationService       │  │ RideSessionService       │  │
│  │ Google Navigation SDK   │  │ Supabase Auth + API      │  │
│  │ route/camera/guidance   │  │ membership + ride state  │  │
│  └────────────┬────────────┘  └────────────┬─────────────┘  │
│               │                            │                │
│  ┌────────────▼────────────┐  ┌────────────▼─────────────┐  │
│  │ GroupOverlayController │  │ RealtimeRideChannel      │  │
│  │ rider markers/status   │  │ location/events/routes   │  │
│  └─────────────────────────┘  └──────────────────────────┘  │
└───────────────────────────────┬─────────────────────────────┘
                                │
                                ▼
                    ┌─────────────────────────┐
                    │        Supabase         │
                    │ Auth / Postgres /       │
                    │ Edge Functions /        │
                    │ private Realtime        │
                    └─────────────────────────┘
```

## 4. Route ownership and canonical-route model

### Leader route selection

The leader creates a ride, selects origin and destination, and sees Google route alternatives. The leader selects one route and confirms **Use this route**. That becomes the ride's canonical route.

The canonical route is represented by a versioned `ride_routes` record containing at minimum:

- `ride_id`
- `version`
- `route_token`
- encoded route polyline/geometry
- total distance
- expected duration
- origin information
- destination information
- travel mode
- creator
- creation timestamp
- active flag or the ride's `active_route_version` pointer

The ride holds the current active route version. Route history is immutable: changing the route creates a new version instead of mutating the old route record.

### Important Google routing constraint

Google route tokens help Navigation SDK reconstruct the planned route and honor its original intent, but Google explicitly notes that the realized route can vary due to dynamic road conditions. Therefore, RideGether will treat the **stored canonical route geometry and version as product truth**, while the Navigation SDK provides driving guidance.

RideGether will not claim that Google can guarantee every rider receives an identical rendered path under every road condition. Instead, it enforces group behavior by continuously checking each rider against the canonical geometry and guiding off-route riders back to a suitable forward rejoin point.

### Route changes

Only the leader may change the canonical route.

When the leader chooses **Change Group Route**:

1. RideGether computes route alternatives from the leader's current position to the existing or newly selected destination.
2. The leader explicitly chooses a replacement route.
3. A new `ride_routes.version` is created.
4. `rides.active_route_version` is updated atomically.
5. A private realtime `route_changed` event is broadcast.
6. Every connected rider fetches and activates the new route version.
7. Riders who reconnect later fetch the latest version before resuming navigation.

The leader going off route does **not** silently redefine the group route. The leader is guided back to the canonical route unless they explicitly change it.

## 5. Ride lifecycle and screen flow

### Home

Primary actions:

- **Create Ride**
- **Join Ride**

A valid shared ride link should bypass Home and open the relevant ride join flow.

### Create Ride — leader

The leader supplies:

- display name
- origin
- destination
- optional ride name
- behind threshold
- travel mode where supported

The app then shows route alternatives. The leader selects a route and confirms it.

### Waiting room

Before the ride starts, members see:

- destination
- selected route summary
- distance and ETA
- leader identity
- current rider list
- share code/link

Only the leader can start the ride.

### Ride start

When the leader presses **Start Ride**:

- ride status becomes `active`
- canonical route version is locked as the active version
- every connected member transitions into navigation
- live rider broadcasting starts

### Late join

Joining remains allowed while a ride is `active`.

A late joiner follows:

```text
Open shared link / enter code
→ enter display name
→ join active ride
→ grant required permissions
→ receive current ride + active route version
→ wait for first usable navigation location
→ enter live navigation directly
→ subscribe to private ride channel
→ start broadcasting own live state
```

An active-ride joiner does **not** enter the waiting room.

### End Ride

Only the leader ends the ride. On end:

- ride status becomes `ended`
- navigation session ends
- live realtime publishing stops
- `last_locations` are cleared
- private realtime membership is revoked or becomes unusable
- a lightweight ride summary may remain

## 6. Live navigation experience

The map itself is the Google Navigation view. RideGether adds group-specific markers and controls without replacing Google's turn-by-turn navigation UI.

Normal live screen priorities:

1. next maneuver / turn card
2. road-following navigation map
3. rider markers
4. ETA / remaining distance
5. compact group controls

The collapsed bottom control row should expose:

- rider count
- Regroup
- SOS

The leader additionally gets access to route management.

### Rider drawer

Expanding the rider list shows concise states such as:

- `Leader — 0 m`
- `You — 230 m behind`
- `Rahul — 310 m behind`
- `Ankit — 1.2 km behind ⚠`
- `Priya — location stale`
- `Sameer — off route, rejoining`

The screen must remain readable while riding and avoid dense interaction surfaces.

## 7. Live location and realtime data model

### High-frequency live state

While actively navigating, each phone sends a compact state update approximately every 2–3 seconds over a **private Supabase Realtime Broadcast channel**.

Payload shape:

```text
memberId
latitude
longitude
speedMps
headingDeg
accuracyM
routeProgressM
navigationState
routeVersion
recordedAt
```

This stream is ephemeral and is used for smooth moving rider markers and immediate group state.

### Recoverable snapshot

Approximately every 10–15 seconds, each phone updates only its latest recoverable location in `last_locations`.

This provides:

- reconnect recovery
- stale-state calculation
- latest emergency location
- initial state for newly joined/reconnected riders

It deliberately avoids building a permanent GPS trail.

### Suggested freshness states

- 0–10 seconds since last update: `LIVE`
- 10–30 seconds: `DELAYED`
- over 30 seconds: `LOCATION_STALE`

The UI may tune exact thresholds after road testing, but stale-state transitions must be debounced to avoid flicker.

## 8. Route progress and left-behind detection

Straight-line geographic distance is not suitable for determining whether a rider is behind on a winding road. RideGether will compute progress along the canonical route.

Example:

```text
Leader progress: 31,450 m
Rahul progress:  30,620 m
Gap:                830 m behind
```

### Detection rules

- Use the ride's configured `behind_threshold_m` as the main threshold.
- Give a private early warning to the rider at a lower fraction of that threshold, e.g. ~75%.
- Notify the leader only if the rider remains beyond the main threshold for a persistence window, initially 20–30 seconds.
- Use hysteresis for clearing the warning so an 800 m threshold does not flap at 799/801 m.
- If the rider is `OFF_ROUTE`, suspend normal behind-gap evaluation and show `Off route, rejoining` instead.
- When the rider rejoins the canonical route, resume route-progress evaluation.

No Regroup or SOS action is triggered automatically by left-behind detection.

## 9. Off-route behavior and rejoining

If any rider misses a turn:

1. RideGether detects meaningful deviation from the canonical route geometry.
2. The rider is marked `OFF_ROUTE`.
3. RideGether selects a sensible **forward** rejoin point on the canonical route.
4. Navigation guidance takes the rider to that rejoin point.
5. After rejoining, navigation continues along the canonical group route.

The rider must not be silently switched to an independent fastest route to the final destination.

If the canonical route becomes genuinely unusable because of a closure or routing restriction, the app should surface that condition to the leader. The leader explicitly selects a replacement route, which becomes a new canonical route version for everyone.

## 10. Regroup behavior

Any rider may request **Regroup**.

The request is a deliberate group event containing:

- requester identity
- latest location
- route progress
- timestamp

The leader receives a prominent prompt and may:

- continue
- slow down
- set a regroup point

A regroup point should preferably be chosen on or near the canonical route. Setting a regroup point does not automatically redefine the entire group route.

## 11. SOS behavior

SOS is always an explicit human action and should require a short press-and-hold to reduce accidental activation.

The event contains:

- rider identity
- latest available location
- route progress
- timestamp
- emergency severity

The rider's marker becomes visually distinct for the group. The leader can:

- view the rider
- call/contact the rider where supported
- choose to navigate/respond
- acknowledge/resolve the emergency

SOS does not automatically divert the entire group.

## 12. Connectivity and recovery

### Rider network loss

If a rider stops sending live updates:

- retain the last marker
- transition through `DELAYED` to `LOCATION_STALE`
- notify the leader only after persistence, not on every brief packet loss
- when connectivity returns, fetch current ride state and route version before resuming normal publishing

### Leader network loss

If the leader disconnects:

- all riders continue navigating the already-downloaded canonical route
- no rider is automatically promoted
- canonical route changes are unavailable until the leader reconnects
- riders continue sharing state with each other if Realtime connectivity is otherwise available

Backup-leader/failover is explicitly deferred from V2 MVP.

## 13. Supabase data model

The existing tables remain useful and will be evolved rather than replaced.

### `rides`

Key fields:

- `id`
- `code`
- `name`
- `leader_user_id`
- `status` (`waiting`, `active`, `ended`)
- `origin_place_id`
- `origin_name`
- `destination_place_id`
- `destination_name`
- `travel_mode`
- `behind_threshold_m`
- `active_route_version`
- `started_at`
- `ended_at`
- timestamps

### `ride_routes` — new

- `id`
- `ride_id`
- `version`
- `route_token`
- `encoded_polyline`
- `distance_m`
- `duration_s`
- origin metadata
- destination metadata
- `travel_mode`
- `created_by`
- `created_at`

Uniqueness: `(ride_id, version)`.

### `ride_members`

Add or maintain:

- `id`
- `ride_id`
- `user_id`
- `display_name`
- `role`
- `joined_at`
- `left_at`
- `last_seen_at`
- latest `route_progress_m`
- latest `navigation_state`
- latest `route_version`

### `last_locations`

Latest-only state:

- `ride_id`
- `member_id`
- latitude / longitude
- speed
- heading
- accuracy
- `route_progress_m`
- `navigation_state`
- `route_version`
- `recorded_at`

Unique key: `(ride_id, member_id)`.

### `ride_events`

Events include:

- `talk`
- `regroup`
- `fuel`
- `break`
- `sos`
- `falling_behind`
- `stopped`
- optional future route/system event types

The table stores event state for recovery/acknowledgement, while immediate event delivery can also use private realtime Broadcast.

### `ride_access`

Remains the membership/access table mapping an authenticated user to a member in a ride.

## 14. Authentication and authorization

RideGether continues to use Supabase anonymous authentication for low-friction joining. Anonymous Supabase users still receive authenticated sessions and therefore participate in RLS/Realtime authorization as authenticated users.

Before public launch, enable bot-abuse protection such as CAPTCHA/Turnstile for anonymous sign-ins.

### Private realtime authorization

Realtime topics must be private and ride-scoped, for example:

```text
ride:<ride_id>:live
```

Access to that topic must be authorized through Supabase Realtime RLS so only a user with a valid `ride_access` membership can subscribe/send.

A guessed ride ID must never be sufficient to receive rider locations.

### Backend mutation pattern

Sensitive ride mutations remain backend-controlled through authenticated Edge Function calls or equivalent server-side logic, including:

- create ride
- join ride
- start ride
- end ride
- change canonical route
- leave ride
- leader-only actions
- event acknowledgement/resolution

The service-role/secret key must never ship in the Flutter app.

## 15. Navigation abstraction

Because the Google Flutter navigation plugin is Beta, RideGether will not call it directly throughout UI/business code.

Define an internal interface similar to:

```text
NavigationService
  initialize()
  dispose()
  loadCanonicalRoute(route)
  startGuidance()
  stopGuidance()
  setRejoinTarget(point)
  streamSnappedLocation()
  streamRouteStatus()
  streamRouteProgress()
  addOrUpdateRiderMarker()
  removeRiderMarker()
```

Product logic depends on this abstraction. Platform/plugin quirks stay inside a Google-specific implementation.

## 16. Website/deep-link role

`ridegether.netlify.app` remains the share surface.

Shared URL concept:

```text
https://ridegether.netlify.app/ride/ABCD-1234
```

Desired behavior:

- if app is installed: open the ride in RideGether via universal/app link
- if app is not installed: show ride preview and app installation/open instructions
- the web experience does not attempt to provide full turn-by-turn V2 navigation

The existing browser MVP can remain available during migration but is no longer the primary riding client.

## 17. Privacy and retention

V2 does not persist a rider's full movement history by default.

- 2–3 second updates: ephemeral realtime
- 10–15 second updates: overwrite latest snapshot only
- end of ride: clear `last_locations`
- retain only ride metadata, route versions, and events necessary for ride summary/audit

A future "Save my ride" feature, if added, must be opt-in and separately designed.

## 18. Error handling and user-facing states

The app must map backend/SDK failures to product language. Raw SDK or Edge Function errors must not be shown directly to riders.

Examples:

- `ride_not_found` → **This ride has ended or no longer exists.**
- stale route version → silently fetch the current version, then retry.
- location unavailable → **Waiting for your location…**
- realtime disconnected → **Connection lost — navigation continues.**
- member removed/ride ended → exit live session with a clear message.
- canonical route unavailable → leader receives a route-change prompt; riders retain the last known route until replaced.

## 19. Testing strategy

### Unit tests

- route-gap calculation
- route-progress projection
- left-behind persistence/hysteresis
- stale-state transitions
- route-version transitions
- role/leader permission rules
- late-join state selection

### Integration tests

- create → join → start → live state
- late join while active
- leader route change propagates to riders
- off-route rider rejoin flow
- reconnect with stale route version
- SOS/regroup delivery
- ended ride rejection
- private Realtime authorization

### Device tests

At minimum test:

- one Android leader + one Android rider
- one iPhone leader + one iPhone rider
- mixed Android/iPhone group
- background/foreground transitions
- temporary network loss
- GPS degradation
- phone lock/unlock during active navigation
- long ride session and battery impact

Actual road testing is required before public release because route deviation, stale thresholds, location frequency, and left-behind thresholds cannot be validated adequately with simulator-only tests.

## 20. MVP acceptance criteria

RideGether V2 MVP is successful when all of the following are true:

1. Android and iPhone users can create/join the same ride.
2. The leader chooses one route before starting.
3. All joined riders navigate using that canonical route intent.
4. A rider can join after the ride has started and enter navigation directly.
5. Other riders appear as live markers on the navigation map.
6. Live markers update smoothly without writing a permanent GPS trail.
7. Off-route riders are guided back toward the canonical route.
8. Route-aware left-behind alerts work with persistence and hysteresis.
9. Regroup and SOS events reach the group reliably.
10. Only the leader can change the canonical route or end the ride.
11. A leader route change propagates to all connected riders and is recovered by reconnecting riders.
12. Non-members cannot access private live rider data.
13. Navigation keeps functioning when the leader temporarily disconnects.
14. Ending a ride stops live sharing and clears latest-location snapshots.
15. User-facing errors are understandable and do not expose raw backend/SDK errors.

## 21. Explicitly deferred features

Not part of the first V2 implementation:

- automatic backup leader / leader election
- permanent ride-history/GPS recording
- in-app voice chat
- public ride discovery
- social profiles/following
- payments
- advanced ride analytics
- automatic emergency-service calling

These may be designed later without changing the core canonical-route model.

## 22. Delivery sequence

Implementation should proceed in vertical slices rather than building all backend or all UI first:

1. Flutter shell + Android/iOS Google Navigation setup.
2. Supabase anonymous auth + session bootstrap.
3. Create/join/waiting-room parity with current web backend.
4. Route selection + canonical `ride_routes` storage.
5. Start ride + embedded navigation.
6. Late join into active navigation.
7. Private realtime channel + live rider markers.
8. route progress + off-route/rejoin behavior.
9. left-behind alerting.
10. Regroup/SOS.
11. leader route changes/version propagation.
12. deep links + Netlify landing integration.
13. device/road testing, abuse protection, privacy hardening, release preparation.

## 23. External platform facts used by this design

- Google Navigation for Flutter supports Android and iOS and is currently Beta/pre-1.0.
- Current package requirements list Android API 24+ and iOS 16.0+.
- Google Routes API route tokens can be passed to Navigation SDK to reconstruct a planned route, but the realized route may vary due to dynamic conditions.
- Supabase recommends private Realtime channels with authorization for production use; Broadcast is suited to low-latency ephemeral messages.
- Supabase anonymous users receive authenticated sessions; CAPTCHA/Turnstile is recommended to reduce anonymous-signup abuse.

Reference documentation:

- https://developers.google.com/maps/documentation/cross-platform/navigation
- https://pub.dev/packages/google_navigation_flutter
- https://developers.google.com/maps/documentation/routes/route_token
- https://supabase.com/docs/guides/realtime/broadcast
- https://supabase.com/docs/guides/realtime/getting_started
- https://supabase.com/docs/guides/auth/auth-anonymous

