# Task 9 report: active navigation group lifecycle

## Delivered

- `GoogleNavigationHost` now forwards its required native map callback without
  invoking navigation UI methods, preserving the Samsung startup workaround.
- `LiveNavigationScreen` gates group sharing on an active ride, connects the
  private channel, refreshes authoritative state before starting the publisher,
  and publishes navigation progress samples.
- Realtime reconnects pause publication, refresh authoritative members and
  snapshots, replace the merge state, and resume publication. Parent updates
  also replace authoritative state.
- Native map creation attaches one marker overlay. Remote-only marker states
  continue through the existing membership merge and renderer; avatar loading
  remains best effort.
- Realtime, publisher, and marker failures use a compact banner while Google
  navigation remains visible.
- Teardown is guarded against async races and runs publisher, channel, group
  controller, overlay, avatar-session cache, and navigation cleanup in order.
- Active sharing now stops as soon as the session enters loading, waiting,
  error, or ended state. It can restart after a later active transition.
- Startup waits for the channel's asynchronous `subscribed` event. Every later
  subscribed event is queued in an error-resilient serialized tail, so each
  transition performs pause, authoritative refresh, replacement, and resume
  without overlap or stale resume. Navigation retries stop publication before
  rebinding the new progress stream.
- Concurrent session refresh callers share the same in-flight authoritative
  request.
- The app router now passes the existing ride session controller, Ride API,
  Supabase client, and avatar repository through the active ride screen.

## TDD and verification

- Added deterministic widget lifecycle coverage for active-to-loading teardown,
  ended-state suppression, asynchronous initial subscription, serialized later
  subscriptions, waiting rides, compact channel errors, remote-only map
  markers, and authoritative `didUpdate` replacement. The tests use
  controllable channel events and recording publisher, group, and overlay
  factories.
- RED was verified by temporarily removing the active status gate: the waiting
  test invoked the channel factory and failed with `StateError`. Restoring the
  gate produced GREEN.
- RED was also verified by removing the initial subscribed gate: the active
  test observed an early state refresh before subscription. Restoring the gate
  produced GREEN.
- RED was verified with a blocked first recovery refresh: two subscribed events
  initially produced one refresh gate. The serialized tail now produces two
  ordered recovery cycles after both gates are released.
- RED was verified by releasing an old blocked recovery after replacing an
  inactive session with a fresh active lifecycle; stale work disposed the new
  channel. Enqueue-generation guards now make stale recovery a no-op.
- `flutter test test/navigation/live_navigation_screen_test.dart test/rides/live_session_test.dart` passed: 16 tests.
- `flutter analyze` passed with no issues.
- Full `flutter test` passed: 137 tests.
- `git diff --check` passed.
