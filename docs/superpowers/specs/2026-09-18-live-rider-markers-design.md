# RideGether Live Rider Markers Design

## Goal

Add the core group-riding experience to the existing Android navigation flow: while a ride is active, every device publishes its latest location and renders every other active rider as a moving marker on the Google Navigation map. The current rider continues to use Google's navigation arrow and is never duplicated as a RideGether marker.

This slice includes optional profile photos, initials fallback, private live location delivery, latest-location recovery, freshness states, and marker lifecycle cleanup. Regroup, SOS, left-behind alerts, and iOS UI integration remain later work.

## User experience

The Create Ride and Join Ride forms allow an optional profile photo selected from the camera or gallery. Photo selection never blocks creating or joining a ride. The app requests and uploads the image only after authenticated ride membership exists. If selection, compression, upload, or download fails, the rider remains in the ride and other devices use initials.

Initials use the first grapheme of the first and last non-empty name parts. `Aman Kumar` becomes `AK`. A single-part name uses its first two graphemes, or one grapheme when only one is available.

During active navigation:

- the current rider remains Google's navigation arrow;
- each other active member has exactly one RideGether marker;
- the marker uses a circular profile photo when available;
- otherwise it uses a deterministic colored circle with initials;
- a short name label is included in the marker bitmap;
- delayed markers are visually muted after 10 seconds without an update;
- stale markers remain visible but clearly stale after 30 seconds;
- leaving a ride removes that rider's marker;
- ending the ride removes all group markers and stops location sharing.

The app does not place rider markers in the waiting room because active navigation and its road-snapped location stream have not started. The existing waiting-room rider list remains the membership confirmation UI.

## Data and transport architecture

Each active device publishes a compact `LiveRiderState` on a private Supabase Realtime Broadcast topic named `ride:<rideId>:live`. The normal interval is 2.5 seconds, using the most recent valid road-snapped Navigation SDK location.

The payload contains:

- `memberId`
- `latitude` and `longitude`
- optional `speedMps`, `headingDeg`, and `accuracyM`
- `routeProgressM`
- `navigationState`
- `routeVersion`
- `recordedAt`

The broadcast contains no display name, photo bytes, storage URL, access token, or permanent location history. Static member presentation comes from the authorized ride-state response.

Every 12 seconds, independently of broadcast cadence, the app sends a `location` action to `ride-api-v2`. The backend validates ride membership, coordinates, route version, navigation state, progress, and timestamp, then upserts the `(ride_id, member_id)` row in `last_locations`. State refresh and reconnect recovery use these latest-only rows. Existing ride-end and leave operations continue deleting the corresponding location rows.

The Flutter ride-state model will retain the backend's `locations` array instead of discarding it. On channel connection or reconnection, the client fetches authoritative ride state first, applies membership and latest snapshots, and only then resumes broadcasting.

## Authorization and privacy

The Realtime channel is private. Policies on `realtime.messages` allow broadcast send and receive only when `auth.uid()` has a matching active `ride_access` row for the ride UUID encoded in the topic. Guessed ride IDs provide no access.

Profile photos use a private `ride-avatars` Storage bucket. The object path is `<owner-user-id>/avatar.jpg`. Owners may upload, replace, download, or delete their own object. Another authenticated user may download it only while both users share an active `ride_access` ride. A security-definer database helper performs this common-ride check without exposing membership tables through Storage RLS recursion.

`ride_members.avatar_path` stores the optional path. A `set_avatar` backend action verifies that the path belongs to the authenticated user's folder before associating it with that user's active membership. Member JSON exposes `avatarPath`, never a privileged or long-lived public URL. Clients download authorized avatar bytes through Supabase Storage and cache them for the active session.

Location sharing starts only after a ride becomes active and stops on leave, end, screen disposal, logout, or loss of membership. High-frequency locations are ephemeral and are not inserted as history rows.

## Flutter components

The implementation adds these boundaries:

1. `RealtimeRideChannel` owns private Supabase channel connection, typed serialization, broadcast send/receive, reconnect state, and malformed-payload rejection.
2. `LiveStatePublisher` receives navigation progress samples, broadcasts at 2.5 seconds, persists at 12 seconds, and stops both loops together.
3. `GroupRideController` combines current membership, recoverable snapshots, and realtime updates into one marker-state stream. It ignores the current member ID and removes departed members.
4. `RiderAvatarRepository` selects/compresses the optional image, uploads it after membership exists, and loads authorized avatar bytes with initials fallback.
5. `RiderMarkerRenderer` creates local circular marker bitmaps from an avatar or initials. Marker visual generation remains independent of Google map APIs.
6. `GoogleGroupOverlayController` is the only layer that calls `GoogleNavigationViewController.addMarkers`, `updateMarkers`, `removeMarkers`, and image registration APIs. It keeps one native marker per member ID and updates rather than duplicates it.
7. `NavigationSessionController` exposes navigation progress samples containing the road-snapped location, canonical-route projection, and current navigation state. The group publisher consumes these samples without changing guidance behavior.

`GoogleNavigationHost` reports its created map controller to the overlay layer. If realtime or marker rendering fails, Google guidance continues and a compact non-blocking connection message appears.

## Freshness and movement

Incoming states are accepted only when coordinates and timestamps are valid, the member is currently active, and the update is newer than the last accepted update for that member. Position updates replace the existing marker. The first implementation animates between accepted points over a short bounded interval; it does not extrapolate beyond the last received GPS point.

Freshness is calculated from `recordedAt` using three states:

- `live`: 0–10 seconds
- `delayed`: over 10–30 seconds
- `stale`: over 30 seconds

A three-second debounce prevents visual flicker around thresholds. Stale markers stay at their last known position so riders can understand where contact was lost.

## Failure behavior

- Realtime disconnect: navigation continues, markers retain last positions, and the app reconnects with bounded backoff.
- Reconnect: fetch authorized ride state and latest snapshots before resuming publication.
- Snapshot failure: realtime continues and persistence retries on the next 12-second opportunity.
- Broadcast failure: the local navigation session continues; connection state becomes visible.
- Avatar failure: use initials without blocking membership or navigation.
- Malformed, future-dated, non-finite, out-of-range, unknown-member, or older realtime payloads are ignored.
- Membership revoked or ride ended: stop publishing, disconnect the private channel, and remove markers immediately.

## Schema and backend changes

- Add nullable `avatar_path` to `ride_members`.
- Create private `ride-avatars` bucket and owner/common-ride Storage policies.
- Add private Realtime send/receive policies tied to `ride_access`.
- Add `set_avatar` action to associate an owner-scoped avatar path.
- Add `location` action and storage dependency to validate and upsert latest state.
- Expand location mapping with speed, heading, accuracy, progress, navigation state, and route version.
- Keep current cleanup behavior for `last_locations` on leave/end.

Migrations are additive and safe for existing rides. A missing avatar path or latest location remains valid.

## Testing and acceptance

Test-driven implementation covers:

- initials generation, including extra whitespace and single-part names;
- live payload round trips and malformed/stale rejection;
- independent 2.5-second broadcast and 12-second snapshot cadences;
- own-member filtering and one marker per other member;
- update-in-place and member-removal behavior;
- live/delayed/stale transitions and debounce;
- publisher shutdown on leave, end, and disposal;
- backend rejection of non-members and invalid location/avatar inputs;
- SQL authorization proving unrelated authenticated users cannot access channels, snapshots, or avatars.

The Android multi-device acceptance test passes when:

1. Two devices join the same ride and both appear in the waiting-room list.
2. After the leader starts, each device shows only the other rider's marker within five seconds.
3. A provided profile photo appears on the other device; no-photo riders show correct initials.
4. Marker position changes as the other device moves without creating duplicate markers.
5. Network loss transitions the remote marker through delayed and stale while local navigation continues.
6. Reconnection restores the latest snapshot, then resumes live movement.
7. Leave removes one marker and end removes all markers and stops publication.
8. Existing route selection, Navigation SDK guidance, and the release R8 fix continue passing on the Galaxy Tab S9 FE+.
