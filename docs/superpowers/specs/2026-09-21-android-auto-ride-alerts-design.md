# RideGether Android Auto and ride-alert design

Date: 2026-09-21

## Purpose

RideGether will extend an active group ride onto Android Auto while keeping ride creation, joining, profile setup, and route selection on the phone. The car display will show the existing guided route, other riders, safe one-tap communication controls, and incoming group alerts. Phone and car surfaces will share one navigation session and one alert-audio owner.

This work also strengthens message and SOS delivery on Android phones. Ordinary group messages receive a short pleasant chime. An incoming SOS receives an urgent repeating sound that stops locally only when that rider acknowledges the SOS or globally when the sender or leader resolves it. Navigation mute affects Google turn-by-turn prompts only.

## Success criteria

- A rider can start a ride on the phone, connect Android Auto, and see the same active guidance session on the car display.
- Android Auto shows turn guidance, ETA, the group route, and other riders' markers.
- Android Auto provides SOS, Message, Mute navigation, and End navigation actions through driver-safe templates.
- An ordinary message produces one pleasant chime and a temporary visual alert on the phone and connected car display.
- An incoming SOS identifies the rider and shows the fastest-route distance and ETA from the receiver to that rider.
- SOS audio repeats until the receiving rider acknowledges it, even when RideGether's navigation or future group-message audio is muted.
- Each rider acknowledges independently. One rider's acknowledgement does not silence other riders' devices.
- An offline acknowledgement stops the local alarm immediately, survives process restart, and synchronizes automatically after connectivity returns.
- A phone connected to Android Auto plays one alert sound through the active audio route rather than duplicating phone and car sounds.
- Realtime reconnect and state refresh recover missed messages, unresolved SOS events, and pending acknowledgements without replaying handled events.

## Scope

### Included

- Projected Android Auto support using the Android for Cars App Library.
- A native Android car app service, session, and navigation screen.
- Integration with the vendored Google Navigation for Flutter Android Auto bridge.
- Phone and car actions for preset messages, voice-composed custom messages, and SOS.
- Phone and car presentation of incoming messages and SOS events.
- Native Android alert audio and ongoing SOS notification handling.
- Per-rider SOS acknowledgement persistence and synchronization.
- Fastest-route distance and ETA calculation for each SOS receiver.
- Recovery across temporary network loss, screen-off operation, activity backgrounding, and ordinary process recreation.
- Desktop Head Unit testing followed by testing on a physical Android Auto head unit when available.

### Excluded

- Creating or joining a ride from the car display.
- Profile or avatar editing from the car display.
- Route-mode or route-alternative selection from the car display.
- Android Automotive OS distribution as a standalone in-car application.
- Firebase Cloud Messaging. It can later extend delivery when no active ride process exists.
- Bypassing device hardware volume, Android Do Not Disturb, or an explicit force-stop.
- Automatically replacing the group's destination with the SOS rider's location.

## Platform architecture

### Shared navigation session

The existing Flutter `GoogleMapsNavigator` session remains authoritative for route setup, route guidance, audio-guidance state, arrival, and rerouting. Android Auto adds a second map surface to that same Navigation SDK singleton. It does not initialize a second navigator or calculate a separate guidance route for the group destination.

`RideGetherCarAppService` creates `RideGetherCarSession`, which creates `RideGetherNavigationScreen`. The screen extends the vendored plugin's `AndroidAutoBaseScreen`, allowing the plugin's `GoogleMapsAutoViewController` to manage the car map and share the existing navigator state.

The Android Auto `NavigationTemplate` supplies the driver-safe shell. Its action strip contains:

1. SOS
2. Message
3. Mute or unmute navigation
4. End navigation

The map action strip contains map-only controls such as pan and recenter. Create, join, profile, route selection, and unrestricted text entry stay on the phone.

End navigation stops guidance for the current rider and returns the car surface to a non-guiding ride map. It does not end the group ride for every rider. Ending the group ride as leader or leaving the ride remains a phone action so it cannot be triggered accidentally from the car display.

### Ride alert coordinator

A Flutter `RideAlertCoordinator` owns event interpretation. It consumes the current state response and Realtime ride-event stream, deduplicates events by event ID and update timestamp, and derives these local states:

- unseen ordinary messages;
- active SOS events;
- SOS events acknowledged by the current rider;
- locally acknowledged but unsynchronized SOS events;
- resolved SOS events;
- cached fastest-route results.

The coordinator sends commands to a native Android bridge for one-shot message audio, SOS audio start and stop, notification updates, and Android Auto alert content. It also receives native actions such as Acknowledge, Show rider, preset selection, and navigation mute.

The coordinator ignores the current rider's own ordinary messages for notification audio. A rider who sends SOS receives a confirmation and persistent active-SOS state but does not receive the repeating alarm for that same SOS.

### Native Android alert service

`RideAlertService` is the single audio owner for the device. It runs as a correctly declared foreground service during an active ride and exposes idempotent commands keyed by event ID.

It creates separate Android notification channels:

- `ride_messages`: a low-interruption, one-shot pleasant chime;
- `ride_sos`: a high-importance ongoing emergency notification with repeating urgent audio and Acknowledge and Show rider actions;
- the existing navigation channel remains responsible for turn-by-turn operation.

The service maintains the set of locally unacknowledged active SOS IDs. Urgent audio continues while that set is non-empty. If multiple riders send SOS, acknowledging one removes only that event; audio continues until all active SOS events are locally acknowledged or resolved.

When Android Auto is connected, Android routes the single service audio instance to the active car audio route. The car surface does not start another sound player.

The service begins while the app is visible when an active ride starts and required permissions are available. It stops and removes ride-alert notifications when the rider leaves, the ride ends, or all ride resources are disposed. It declares the `location` foreground-service type for active navigation and group location sharing. While continuous SOS audio is playing, it also declares and activates the `mediaPlayback` type as required by the target Android version. Both uses are declared in the Play Console before release.

## Android Auto presentation

### Active guidance

The car screen renders the Navigation SDK map, route line, maneuver card, travel estimate, and other riders' markers. Marker imagery follows the phone behavior: a compact profile photo when available, otherwise the rider's initials. The current rider does not receive a duplicate group marker.

### Sending a message

The Message action opens a short preset list containing the existing RideGether options, including Slow down, I am stopping, five- or ten-minute break, Fuel stop, Restroom stop, Food/water stop, Mechanical issue, All good, and Call me when safe.

A Custom message action invokes Android Auto's supported voice-reply path. Keyboard entry is not offered while driving. Sending returns directly to navigation and gives a short confirmation.

### Sending SOS

The SOS action opens a confirmation step to prevent accidental activation. Confirmation creates the same backend SOS event as the phone flow and includes the sender's latest accurate position, route progress, and route version when available. The car and phone then show that the rider's SOS is active.

### Incoming message

An incoming ordinary message produces one pleasant chime and a temporary in-context navigation alert containing the sender's name and message. It does not interrupt or mute navigation guidance. If an SOS alarm is active, ordinary message audio is suppressed, although the message remains available visually.

### Incoming SOS

An incoming SOS produces an ongoing notification and an Android Auto navigation alert. Both show:

- sender display name;
- avatar or initials where the host supports it;
- fastest-route distance and ETA;
- age of the SOS rider's location;
- Acknowledge;
- Show rider.

Show rider focuses the map on the SOS rider without replacing the current navigation destination. The SOS marker receives a distinct urgent visual treatment. Acknowledging returns to navigation, stops the local alarm immediately, and changes the local state to acknowledged or acknowledged-waiting-to-sync.

## Data model

### Per-rider acknowledgement table

Add `public.ride_event_acknowledgements` with:

- `event_id uuid` referencing `ride_events(id)` with cascade deletion;
- `member_id uuid` referencing `ride_members(id)` with cascade deletion;
- `acknowledged_at timestamptz not null`;
- primary key `(event_id, member_id)`.

Row-level security and Edge Function validation require that the caller is an active member of the event's ride and that the event is an SOS. Inserts use upsert semantics so offline retries are idempotent.

The existing event-level `acknowledged` fields remain readable for compatibility during migration but no longer determine whether an individual receiver's alarm stops. New acknowledgements do not change the event from `open` to `acknowledged`; they upsert the member record instead. Both legacy `open` and `acknowledged` SOS rows are treated as active until the event becomes `resolved`. Resolution remains event-wide through the existing event status.

Ride state and event payloads expose acknowledgement data sufficient to derive:

- `acknowledgedByMe` for the current member;
- acknowledgement count;
- acknowledging member IDs and timestamps for the sender and leader display.

Acknowledgement inserts broadcast a ride event update so connected riders refresh promptly.

### Pending local acknowledgement

Native durable storage records each pending acknowledgement using ride ID, event ID, member ID, acknowledgement time, and synchronization status. Pressing Acknowledge performs this local write before stopping audio.

Flutter drains the pending queue when online. A successful or idempotent backend response removes the entry. If the SOS was already resolved, the entry is also removed. Authentication or membership failure retains a visible error but does not restart an alarm the rider already acknowledged locally.

## Fastest-route distance and ETA

The backend adds a member-authorized SOS route operation. Its inputs are the ride ID, SOS event ID, receiver location, and receiver location timestamp. The server obtains the SOS rider's newest valid live location, falling back to the coordinates captured on the SOS event.

The server calls Google Routes `computeRoutes` with:

- origin: receiving rider's current location;
- destination: SOS rider's selected location;
- travel mode: the ride's active car or motorcycle mode;
- routing preference: `TRAFFIC_AWARE_OPTIMAL`;
- requested fields limited to distance, duration, and route identity needed for caching.

The operation does not alter the canonical group route or the Navigation SDK destination.

Each result includes distance meters, duration seconds, SOS location timestamp, receiver location timestamp, and calculation timestamp. The client caches it by event and receiver. It calculates immediately when the SOS arrives, then refreshes no more than once every 30 seconds when either endpoint has moved at least 100 metres. It also refreshes a result older than two minutes when the alert is opened, while coalescing concurrent requests.

When offline, the app displays the cached route distance and its calculation age. If no cached result exists, it displays `Route distance unavailable offline`. It does not substitute straight-line distance.

## Audio and mute rules

- Navigation mute changes only Google Navigation SDK audio guidance between silent and alerts-and-guidance.
- Ordinary messages play one brief pleasant chime.
- A future group-message mute may silence ordinary message chimes but cannot silence SOS.
- SOS audio repeats while at least one active SOS is locally unacknowledged.
- Pressing Acknowledge stops the local SOS immediately, including while offline.
- Resolving the SOS stops it for all connected riders and on recovery for disconnected riders.
- The sender does not receive repeating audio for their own SOS.
- The service requests appropriate audio focus and relinquishes it promptly after message playback or SOS termination.
- Hardware volume, Do Not Disturb, operating-system policy, and force-stop remain authoritative.

The pleasant message chime and urgent SOS sound are bundled app assets with distinct duration, cadence, and perceived urgency. Neither asset contains speech, copyrighted music, or a harsh continuous tone. The implementation will expose both through test seams so automated tests do not play real audio.

## Lifecycle and recovery

- Starting an active ride starts the alert coordinator and native service.
- Backgrounding the activity or turning off the screen keeps the active-ride foreground service and event processing alive within Android's permitted lifecycle.
- Connecting Android Auto attaches a car surface to the existing navigator and alert state.
- Disconnecting Android Auto destroys only the car surface; phone guidance and alert audio continue.
- Realtime reconnection is followed by an authoritative state refresh.
- Process recreation reloads pending acknowledgements, handled event IDs, active ride identity, and cached SOS route summaries before deciding whether to play audio.
- An unresolved SOS that the current rider has not acknowledged resumes alarming after recovery.
- A locally acknowledged pending SOS remains silent while synchronization retries.
- A rider who joins while an SOS is active receives that SOS during initial state loading and must acknowledge it independently.
- Leaving or ending the ride clears local ride-alert state and stops the service.
- An explicit Android force-stop prevents all background work until the user opens RideGether again.

## Error handling

- Message sound failure does not block displaying or receiving the message.
- SOS audio failure keeps the ongoing notification and visible SOS state, records diagnostics, and offers notification-permission or system-setting guidance when applicable.
- Offline acknowledgement stops local audio, shows `Acknowledged — waiting to sync`, and retries automatically.
- A permanent acknowledgement authorization failure shows a persistent synchronization error without replaying locally acknowledged audio.
- Fastest-route failure shows the last cached result with its age. With no cache, it shows route distance unavailable.
- Stale SOS location is labeled with its age. Missing location shows `Rider location unavailable` while retaining Acknowledge.
- Car surface creation failure leaves phone navigation active and records a visible diagnostic on the phone.
- Android Auto disconnection during an alert transfers presentation to the phone without starting a second audio instance.
- Duplicate Realtime, poll, notification-action, or retry deliveries are idempotent by event ID and member ID.

## Security and privacy

- Only current ride members can read ride events, rider locations, acknowledgement records, or SOS route summaries.
- Only the current member can create their own acknowledgement record.
- Only the SOS sender or ride leader can resolve an SOS.
- Google web-service keys remain in Supabase secrets. No backend key is added to the APK.
- The Android-restricted Maps and Navigation key remains manifest-injected from `secrets.properties`.
- Route calculation accepts coordinates only after membership validation and does not expose another rider's location outside the active ride response.
- Pending local acknowledgement data contains identifiers and timestamps only, with no API keys.

## Testing strategy

### Dart tests

- Event deduplication and own-event suppression.
- One-shot message sound commands.
- SOS start, local acknowledgement, resolution, and multiple-active-SOS behavior.
- Pending acknowledgement recovery and retry transitions.
- Navigation mute independence from messages and SOS.
- Route-summary caching, refresh thresholds, stale labels, and offline fallback.
- Phone-to-car state projection and no duplicate audio commands.

### Backend tests

- Per-rider acknowledgement authorization and idempotency.
- One rider's acknowledgement does not acknowledge another rider.
- Sender and leader resolution permissions.
- State responses and broadcasts contain correct acknowledgement summaries.
- SOS route requests validate membership and use the ride travel mode with `TRAFFIC_AWARE_OPTIMAL`.
- Missing, stale, or invalid locations produce explicit safe responses.

### Native Android tests

- Foreground service command idempotency.
- Message channel and SOS channel configuration.
- Repeating audio starts once and stops after the local acknowledgement write.
- Multiple SOS events keep audio active until all are locally acknowledged or resolved.
- Notification actions persist acknowledgements without an activity.
- Car screen templates expose the approved actions and update alerts.
- Disconnecting the car screen does not stop the shared alert service.

### Device validation

1. Run the Android Auto Desktop Head Unit with a phone-hosted active ride.
2. Validate phone-only messaging, SOS, navigation mute, screen-off behavior, and offline acknowledgement on two physical phones.
3. Connect Android Auto and verify shared guidance, rider markers, all four actions, audio routing, and no duplicate sound.
4. Test normal message, single SOS, simultaneous SOS events, acknowledgement by different riders, resolution, network loss, reconnect, car disconnect, activity recreation, and app process recreation.
5. Compare SOS distance and ETA with Google Maps for the same endpoints and travel mode, accepting normal alternative-route variation while requiring the primary fastest route to be reasonable.
6. Validate on Android 15 hardware and the oldest supported Android API level before Play submission.

## Release constraints

Android Auto navigation support in Google Navigation SDK is a Preview capability. The Play release must follow Android Auto safety review, navigation-app quality requirements, foreground-service declarations, notification permission requirements, and the Google Maps Platform pre-GA terms applicable at submission time.

The first production submission will use the stable Android for Cars App Library already included by the vendored Flutter navigation plugin. Alpha-only car UI components are excluded.
