# SOS and Group Messages Implementation Plan

**Goal:** Let any rider send an SOS or a group message during an active ride. The single message composer provides break-related presets, other quick presets, and a short custom message, with immediate group delivery and durable recovery after reconnect.

**Architecture:** `ride_events` is the authoritative store. Every action is authenticated and persisted by `ride-api-v2`; a Postgres trigger then broadcasts the created or updated event to the existing private `ride:<rideId>:live` topic. The Flutter client merges realtime events with the events returned by the five-second authoritative state refresh, so missed broadcasts recover without creating duplicates. Location broadcasts remain ephemeral and continue on the same private channel under a separate event name.

**Initial product scope:**

- Android first; keep the domain/backend portable for iOS later.
- SOS is a group alert, not an emergency-services call.
- SOS is always visible and requires a two-second press-and-hold.
- Break and message are one feature and use one `Message` button, composer,
  event type, recent-activity list, and notification channel.
- The composer contains break-related presets, general quick-message presets,
  and a custom message field limited to 120 characters.
- Reduce the normal remote-rider marker from its current 96 x 122 bitmap to a
  72 x 92 bitmap (72 px avatar plus a 20 px name area), then confirm legibility
  on both the phone and tablet.
- All active riders can create events and acknowledge events from another rider.
- The event sender or ride leader can resolve an SOS.
- Navigation continues unchanged; no event automatically reroutes the group.

## User experience

### Live navigation controls

Keep the current rider count, join code, navigation audio control, and leave/end action. Add:

- a visible red `SOS` button;
- a `Message` button that opens a large, glove-friendly composer;
- `Code` in the same sheet on narrow phone layouts if the footer becomes crowded.

The SOS button opens a confirmation surface with a two-second hold control. Releasing early cancels. Successful submission gives haptic confirmation and leaves an on-screen `SOS sent` state with a `Cancel SOS` action.

### Receiving an SOS

Every other rider sees a persistent red banner containing the sender, event time, and location freshness. The sender's remote marker receives a red ring and SOS badge. Available actions are:

- `View rider`, which centers the map on the rider;
- `Acknowledge`, available to another active rider;
- `Resolve`, available to the ride leader or sender.

An acknowledged SOS remains visible until resolved. If the sender has no recent location, show `Location unavailable` rather than hiding the SOS. Navigation audio mute does not silence SOS alerts; Android notification/silent-mode settings remain authoritative.

### Unified group messages

One Message sheet offers large presets to minimize typing while riding:

- Slow down
- I am stopping
- Break — 5 minutes
- Break — 10 minutes
- Fuel stop
- Restroom stop
- Food/water stop
- Mechanical issue
- All good
- Call me when safe

Below the presets, `Custom message` accepts at most 120 Unicode characters,
shows a remaining-character count, strips control characters, and disables Send
for blank input. The keyboard and send action must not cover the navigation exit
controls. The UI reminds the rider to type only while stopped or let a passenger
use the phone.

Every message produces a short banner and appears in a compact recent-activity
sheet. Break-related presets use amber styling and remain visible longer than an
ordinary message, but they are still messages: they do not require a separate
acknowledge/resolve lifecycle and never pause guidance or change the route.

The payload contains either a validated preset code or validated custom text,
never both. Custom text is visible only to active members of that ride.

## Event model

Add `RideEvent` and enums in `lib/features/ride_events/domain/`:

```text
RideEvent
  id
  rideId
  memberId
  type: sos | groupMessage
  status: open | acknowledged | resolved
  payload
  latitude/longitude/accuracyM (nullable event-time snapshot)
  routeProgressM/routeVersion (nullable)
  createdAt/updatedAt
  acknowledgedAt/acknowledgedByMemberId
  resolvedAt/resolvedByMemberId
```

Payloads are strictly typed:

- SOS: severity `urgent` for the first release.
- Group message: either one allowed preset code or trimmed custom text of 1–120
  Unicode characters, plus a presentation category of `normal` or `break`.

Reject unknown types, unknown codes, messages containing control characters,
non-finite coordinates, future timestamps, oversized payloads, and events for
waiting/ended rides. Use a client-generated UUID as the event ID so retries are
idempotent. Allow only one unresolved SOS per member.

## Database migration

Create one additive migration and a production-safe deploy copy.

- Retain the existing `ride_events` table and its existing type values.
- Map product `groupMessage` to the existing database type `talk`. Preserve the
  old `break` value for compatibility, but do not create new `break` rows.
- Add `updated_at`, `acknowledged_at`, `acknowledged_by_member_id`, `resolved_by_member_id`, `latitude`, `longitude`, `accuracy_m`, and `route_version` where absent.
- Keep `route_progress_m` from the route migration.
- Add foreign keys for acknowledgement/resolution member IDs.
- Add an index on `(ride_id, status, created_at desc)`.
- Add a partial unique index preventing multiple unresolved SOS rows for one member.
- Add a trigger that publishes INSERT/UPDATE data with `realtime.send(..., 'ride_event', 'ride:' || ride_id || ':live', true)`.
- Broadcast only the event record and validated payload. Do not include auth tokens, profile images, or unrelated location history.
- Keep writes behind the Edge Function; do not add direct client INSERT/UPDATE policies to `ride_events`.

The existing private-channel policies continue limiting the topic to active `ride_access` members. Production still requires Supabase Realtime `Allow public access` to be disabled.

## Backend actions

Extend `ride-api-v2` with:

```text
create_event
acknowledge_event
resolve_event
```

`create_event` must:

1. authenticate and require active ride membership;
2. require ride status `active`;
3. validate the event UUID, type, and typed payload;
4. validate an optional current navigation sample or use the member's latest stored location;
5. insert idempotently and return the authoritative event;
6. enforce a short cooldown for group-message spam while never suppressing a valid first SOS.

`acknowledge_event` must require another active member, update only an open event, and return the authoritative row. `resolve_event` must allow only the event sender or ride leader. Repeating either action returns the current row rather than failing.

Fix the current event mapper while adding these actions: the schema currently has `status`, while the backend mapper checks an `acknowledged_at` field that the baseline migration does not create. After the migration, status remains authoritative and timestamps provide audit detail.

Return recent events in the normal `state` response:

- all unresolved SOS events;
- resolved SOS events from a short recent window;
- the latest 50 group messages;
- deterministic order by `created_at` then `id`.

## Realtime transport

Extend `RealtimeRideChannel` without mixing event payloads into `LiveRiderState` parsing.

- Continue subscribing to `position` for live rider locations.
- Subscribe to `ride_event` for database-triggered event changes.
- Expose separate `states` and `events` streams.
- Validate every incoming event and ignore malformed, future-dated, wrong-ride, or unknown-member data.
- Deduplicate by event ID and keep the row with the newest `updatedAt`.
- On reconnect, fetch authoritative ride state before accepting the channel as recovered.

Database-triggered broadcast is preferred over a second client send because persistence and notification originate from one successful database transaction. If the realtime broadcast is missed, the existing state refresh recovers it.

## Flutter application layer

Add `RideEventController` to own:

- merging state-response events and realtime updates;
- open SOS state;
- recent group-message history;
- create/acknowledge/resolve loading states;
- event deduplication and ordering;
- short-lived foreground banners;
- alert errors that never stop Navigation SDK guidance.

Update `RideApi`, `RideState`, and `RideSessionState` to parse and retain events. Add API methods for the three backend actions. `LiveRideSessionScreen` creates the controller and passes it to `LiveNavigationScreen`; the navigation screen provides its latest valid progress sample when an event is sent.

Add a marker-emphasis method to `GoogleGroupOverlayController` so an SOS changes only the affected remote rider marker. Resolving the SOS restores the normal photo/initials marker.

As part of the marker change, scale the avatar diameter, initials, name text,
freshness stroke, and padding together. Keep the normal marker at 72 x 92.
Render the SOS state inside that same footprint with a red border/badge instead
of enlarging the bitmap. Update the renderer dimension test and verify that the
short name remains readable at normal navigation zoom on both target devices.

## Android alerts

Foreground behavior:

- SOS: persistent in-app banner, vibration, and alert tone.
- Break-category message: amber banner, vibration, and brief tone.
- Other group message: short banner and light haptic feedback.

Background or locked-device behavior:

- add `POST_NOTIFICATIONS` and request it in context when the rider starts or joins an active ride;
- create a high-importance `Ride emergencies` channel for SOS;
- create a default-importance `Ride updates` channel for all group messages;
- open the active ride when the notification is tapped;
- do not use a full-screen intent and do not bypass the user's silent/Do Not Disturb settings.

Local notifications work while the active navigation process and realtime connection remain alive. Reliable delivery after the process is killed requires push delivery (FCM/APNs). Treat that as a release gate for describing SOS as available when the app is closed; until then, label it as an active-ride group alert.

## Seven-rider operating-cost model

Pricing checked on 2026-09-19. This baseline assumes one active ride lasting one
hour, seven connected riders, a 2.5-second position broadcast, a 12-second
location snapshot, a five-second state refresh, and one normal Navigation SDK
destination request per rider.

### Supabase usage per group ride-hour

- Position sends: `7 × 3,600 / 2.5 = 10,080` broadcasts.
- Supabase counts one sent message plus one per receiver. With six receivers,
  each position broadcast counts as seven messages: `70,560` Realtime messages.
- Location snapshots: `7 × 3,600 / 12 = 2,100` Edge Function calls.
- State refreshes: `7 × 3,600 / 5 = 5,040` Edge Function calls.
- Total Edge Function invocations: approximately `7,140` per ride-hour, plus a
  small number of create/join/start/message calls.
- Peak Realtime connections: seven.

Current Supabase quotas and overage rates:

| Plan | Included Realtime | Included Edge calls | Approx. included 7-rider ride-hours |
|---|---:|---:|---:|
| Free | 2 million/month | 500,000/month | 28 hours, limited by Realtime |
| Pro | 5 million/month | 2 million/month | 70 hours, limited by Realtime |

Pro starts at USD 25/month for one Micro project after its compute credit.
Realtime overage is sold in one-million-message packages at USD 2.50, so each
package covers about 14 additional seven-rider ride-hours. Edge overage is USD 2
per one-million-invocation package and is not the first constraint at this size.

Example monthly backend totals, before tax:

| One-hour rides/month | Realtime messages | Edge invocations | Expected Supabase cost |
|---:|---:|---:|---:|
| 10 | 705,600 | 71,400 | USD 0 on Free |
| 25 | 1,764,000 | 178,500 | USD 0 on Free |
| 70 | 4,939,200 | 499,800 | USD 25 on Pro |
| 100 | 7,056,000 | 714,000 | About USD 32.50 on Pro |

Free projects that consistently exceed quota can be restricted rather than
silently charging overage, so production should move to Pro before the Free
Realtime allowance is routinely approached.

### Google Maps Platform

Google bills Navigation SDK when `setDestinations` is called, per destination,
not per hour. A normal seven-rider ride therefore creates seven Navigation
Request events. For an India-eligible billing account, the current free cap is
7,000 Navigation Requests/month, followed by USD 8 per 1,000. That is roughly
1,000 seven-rider ride starts inside the monthly free cap and USD 0.056 per
seven-rider ride above it. A navigation restart or an off-route rejoin can call
`setDestinations` again and adds another billable request.

Creating one ride normally adds one Routes Compute Routes request and two Place
Details requests. The India free caps (70,000 Routes Essentials and 35,000 Place
Details Pro events) are much higher than the expected early usage. Completed
Autocomplete sessions use the no-charge Autocomplete Session Usage SKU; an
abandoned search can create chargeable Autocomplete requests.

Official pricing references:

- https://supabase.com/docs/guides/platform/manage-your-usage/realtime-messages
- https://supabase.com/docs/guides/platform/billing-on-supabase
- https://supabase.com/pricing
- https://developers.google.com/maps/billing-and-pricing/pricing-india
- https://developers.google.com/maps/billing-and-pricing/sku-details
- https://developers.google.com/maps/documentation/places/web-service/session-pricing

### Cost controls to implement or measure

- Change the five-second full-state poll to reconnect-driven refresh plus a
  slower safety poll after event recovery is proven. Moving it to 30 seconds
  reduces Edge calls from about 7,140 to 2,940 per ride-hour.
- Measure whether a five-second adaptive position interval remains visually
  smooth with existing marker interpolation. It would halve Realtime usage to
  about 35,280 messages per seven-rider ride-hour.
- Record Navigation SDK destination-request counts so unexpected restarts or
  repeated rejoin cycles cannot create silent Google billing growth.
- Add monthly quota alerts in Supabase and Google Cloud before public testing.

## Implementation tasks

### Task 1: Domain models and ride-state retention

- Add validated event/domain models and typed payloads.
- Parse events from `state` and retain them through controller state transitions.
- Test legacy responses with no events and malformed payload rejection.

### Task 2: Additive SQL migration and authorization tests

- Extend `ride_events`, add constraints/indexes, and add the private database broadcast trigger.
- Test unresolved-event uniqueness and state transitions.
- Prove an unrelated user cannot subscribe to the ride topic.
- Prove removed members lose channel access after authorization refresh.

### Task 3: Backend event commands

- Add create, acknowledge, and resolve dependency contracts and handlers.
- Validate membership, active status, payload codes, permissions, cooldowns, and idempotency.
- Correct the event mapper and bound the event list returned by `state`.
- Add Deno contract tests for every allowed and rejected transition.

### Task 4: Typed realtime event delivery

- Extend the adapter with a distinct `ride_event` callback and stream.
- Add reconnect/state-refresh reconciliation and event deduplication.
- Preserve current position publishing and marker behavior.

### Task 5: Event controller and actions UI

- Add `RideEventController` and focused unit tests.
- Add the always-visible SOS action and two-second hold component.
- Add one Message sheet containing presets and the 120-character custom field.
- Add banners, recent activity, loading/error states, and accessible semantics.

### Task 6: SOS marker state

- Reduce the standard rider marker from 96 x 122 to 72 x 92 and scale its
  internal drawing constants proportionally.
- Add the red SOS ring/badge to remote rider markers.
- Center the map from `View rider`.
- Restore the normal marker on resolve, leave, or ride end.

### Task 7: Android alert channels

- Add contextual notification permission handling.
- Add emergency and update notification channels.
- Route notification taps back to the active ride.
- Verify behavior when permission is granted, denied, and later disabled in settings.

### Task 8: Regression and two-device acceptance

- Run all Flutter, Deno, SQL/RLS, analysis, and release-build checks.
- Install the same build on the Galaxy tablet and Android phone.
- Exercise both directions: phone SOS to tablet and tablet SOS to phone.
- Verify hold cancellation, one unresolved SOS, acknowledge, resolve, reconnect recovery, and stale/missing location handling.
- Verify every preset, a custom message, the 120-character boundary, blank
  rejection, control-character rejection, and rate limiting.
- Compare the 72 x 92 rider marker on the phone and tablet at normal navigation
  zoom; confirm the photo/initials and short name are readable without covering
  the route.
- Lock each receiving device and verify notification behavior.
- Disable notifications and verify foreground banners still work.
- Disconnect realtime, create/recover an event through authoritative refresh, and confirm no duplicates.
- Confirm navigation, route display, audio mute, join code, and live rider markers still work.

## Acceptance criteria

1. Any active rider can send an SOS only after a deliberate two-second hold.
2. Every connected group member sees the SOS promptly and reconnecting members recover it from `ride_events`.
3. SOS shows the sender and latest available location without exposing data outside the ride.
4. Another rider can acknowledge it; only the sender or leader can resolve it.
5. The remote rider marker remains visibly flagged until resolution.
6. Normal rider markers render at 72 x 92, remain readable, and cover less of
   the route on both target devices; SOS styling does not enlarge them.
7. Any active rider can send a break-related preset, a general preset, or a
   custom message of up to 120 characters from one Message composer.
8. Group messages arrive once, appear in recent activity, and do not require resolution.
9. Missed realtime messages recover through state refresh without duplication.
10. Alerts never stop or restart Google navigation and do not change the canonical route.
11. Leave, end, logout, or loss of membership removes event UI and channel access.
12. Background notifications work when the active navigation process is alive and permission is granted.
13. Existing create/join/routes/navigation/live-marker behavior passes regression testing on both Android devices.

## Deferred work

- Voice chat or voice-message recording.
- Message attachments, reactions, and conversation threads.
- Automatic route changes or group diversion after an SOS or break-related message.
- Automatic calls to emergency services.
- Emergency contact calling before phone numbers and consent are designed.
- Guaranteed closed-app delivery until FCM/APNs device registration and push sending are implemented.
- iOS notification/UI integration.
