# Android Auto ride-alert final-fix report

Date: 2026-09-22

Base reviewed: `e0070f5`

Fix commit: `bc929d0` (`fix: close Android Auto final review gaps`)

## Outcome

Every Critical, Important, and Minor item in `final-review-findings.md` is addressed in the fix commit. No numbered finding is deferred. The complete automated gate is green. The remaining work is acceptance validation that requires Android devices, DHU/a physical car host, and deployed Supabase credentials; it is listed below and does not represent an omitted code finding.

The full `e0070f5..bc929d0` range was self-reviewed after the commit. It preserves a single native alert-audio owner, keeps navigation mute scoped to Google guidance, retains the server-only fastest-road route contract, leaves strict release host validation unchanged, and contains no staged APK, `.kotlin` cache, log, local-properties, or secrets file.

## Inherited-work audit

The worktree contained uncommitted edits and three new files when this wave resumed. They were preserved and audited before extension.

- Correct inherited partial work: the SOS reducer retained an active alarm on presentation-only updates (Critical 1); Car API metadata had moved to `<application>` with minimum API 5 (Critical 2); the stopped-guidance state blocked later restart (Important 7); and route-result validation used material movement instead of timestamp equality (Important 13).
- Correct but incomplete inherited foundation: `SharedPreferences.commit()` conversion, rollback seam, production-contract test scaffolding, service presentation persistence, and sticky-recovery scaffolding.
- Incomplete areas extended in this wave: service-owned chime/focus/cleanup, cold-process recovery, direct Show rider intent handling, Android Auto messaging structure, foreground-start readiness, lifecycle cleanup, polling/location/connectivity wiring, marker ownership, current-SOS selection, confirmed mute replay, and user-visible sync errors.
- The inherited worker left no report or commit. Its untracked files were `DurableAlertWrite.kt`, `RideAlertForegroundReadiness.kt`, and `RideAlertProductionContractTest.kt`; all were reviewed, completed, tested, and committed rather than discarded.
- Formatter-only changes in three ride domain models and `late_join_routing_test.dart` came from the required whole-tree Dart formatting pass. They contain no semantic change.

## RED and GREEN evidence

The final-review audit supplied the original production reproductions. No command transcript survived from the interrupted worker, so RED was not claimed as an executed log. I checked the new eight-item production contract against `e0070f5`: every assertion was red at the base (wrong manifest parent/minimum, asynchronous persistence, notification trampoline, incomplete messaging notification, missing chime/focus cleanup, missing sticky presentation recovery, missing turn-by-turn registration, and missing foreground readiness guard). The base reducer also removed an active SOS on an unacknowledged update, and the Dart tests added here reproduce stopped-guidance restart, delayed-route starvation, missing authoritative polling, legacy acknowledgement, cold recovery, stale marker ownership, urgent alert selection, and mute replay.

GREEN evidence on the final implementation:

- Native pure tests exercise failed durable writes, pending-ack recovery filtering, message deduplication/SOS suppression, and the two-simultaneous-SOS update sequence.
- Native production-contract tests parse the manifest and inspect the minimal Android glue where this machine cannot execute Robolectric framework behavior.
- Dart tests exercise production coordinator/session/projection semantics, including a polling-only flow with no Realtime event, cold-session authorization, terminal teardown failure/success, legacy SOS acknowledgement, route latency under continuous GPS samples, marker detach/reattach, urgent-SOS advancement, and confirmed mute replay in both states.

## Numbered disposition

### Critical

1. **Fixed — routine SOS updates no longer silence alarms.** `RideAlertReducer.present` distinguishes activation, acknowledgement, and a presentation-only update. The service persists the presentation but retains the event in the active alarm set until acknowledgement or resolution. A native test covers A+B, an unacknowledged update to A, and acknowledgement of B.
2. **Fixed — required Car API metadata is valid.** `androidx.car.app.minCarApiLevel=5` is application metadata. The processed release manifest confirms one application-scoped value of 5 and zero service-scoped values. API 5 matches the alert/templates used.

### Important

1. **Fixed — ordinary messages play one native-owned chime.** The service durably deduplicates event IDs, suppresses chimes while SOS is active, requests transient ducking focus, plays `ride_message_chime`, and releases the player/focus on completion, error, stop, or destroy. Navigation audio controls do not affect it.
2. **Fixed — authoritative refreshes reach the coordinator.** Polled events, member names, snapshots, remote live states, connection changes, and alert opening now feed the coordinator. A widget integration test omits Realtime delivery and observes the authoritative refresh.
3. **Fixed — acknowledgement is durable before silence.** Native ride-alert writes use checked synchronous commits with rollback. Phone and notification actions commit the pending acknowledgement before issuing the service acknowledgement command; a failed commit throws/dispatches failure and leaves the alarm active.
4. **Fixed — process recreation restores the active ride.** Sticky service restart reloads presentations and active SOS IDs while excluding pending acknowledgements. App startup reads the stored ride/member identity, reauthorizes through the backend, restores only an active ride with a matching member and route, routes into the live session, and clears terminal stale recovery.
5. **Fixed — service start is permission and foreground ready.** Group alert startup waits for navigation location permission, the bridge requires a visible Activity and granted fine/coarse location permission, and notification permission is requested with a denial explanation without blocking phone navigation/Realtime startup. Foreground service types and API guards remain compatible with API 24–37.
6. **Fixed — leave/end and resource stop clean up correctly.** A terminal intent is carried across the loading transition, successful terminal teardown clears durable state after child disposal, failed leave/end preserves it, and native STOP/END remove SOS and message notifications. Ordinary stop still preserves recovery state.
7. **Fixed — ended guidance cannot restart.** `guidanceStopped` is set before awaiting the SDK, pending route transitions check it before starting guidance, and later location samples continue sharing without restarting turn-by-turn guidance.
8. **Fixed — turn-by-turn updates are registered.** The car screen registers the shared SDK turn-by-turn service for both an already-ready navigator and a later initialization callback, then unregisters it when the screen is destroyed.
9. **Fixed — voice reply follows the messaging-notification contract.** The notification uses `MessagingStyle`, a mutable `RemoteInput` reply action with reply semantics and no UI, plus an immutable mark-as-read action with the correct semantic action.
10. **Fixed — Show rider has no notification trampoline.** The SOS notification uses an Activity `PendingIntent` carrying ride/event identity. `MainActivity` consumes cold and warm intents and persists a cold action until the Flutter event listener attaches. The receiver no longer starts an Activity.
11. **Fixed — simultaneous SOS selection stays actionable.** Projection selects an unacknowledged incoming SOS first, advances/dismisses when selection changes, and does not project ordinary messages over any current SOS.
12. **Fixed — marker ownership follows the attached car surface.** Desired markers cache while detached, each attach creates a new overlay and replays them, detach clears only that surface, initial availability is queried, and missing/stale-host update failures are isolated so phone operation continues.
13. **Fixed — equivalent GPS samples do not starve route results.** The stale guard accepts endpoint movement below 100 metres regardless of sample timestamp; meaningful movement still invalidates and refreshes. A delayed request test supplies continuous equivalent samples.
14. **Fixed — legacy active SOS rows can be acknowledged.** The banner uses `event.isOpen` plus the current rider’s acknowledgement state. A widget test covers a legacy `acknowledged` row that remains independently actionable.

### Minor

1. **Fixed — permanent sync errors are visible.** Phone, native notification, and car presentation carry `syncError`; phone keeps the local waiting-to-sync state visible alongside the actionable error.
2. **Fixed — mute labels use confirmed state.** The car no longer toggles optimistically. Flutter sends state only after the guidance command succeeds and replays both muted and unmuted values on attach/reconnect.
3. **Fixed — projected route summaries show age/offline state.** Shared presentation formatting includes calculated age and an offline marker while retaining the explicit unavailable labels and server-road-route-only data source.

## Files and commit

`bc929d0` changes 34 source/test files (1,145 insertions, 190 deletions):

- Native lifecycle/audio/persistence: `MainActivity.kt`, `RideAlertService.kt`, `RideAlertStore.kt`, `RideAlertBridge.kt`, `RideAlertActionReceiver.kt`, `RideAlertReducer.kt`, `DurableAlertWrite.kt`, and `RideAlertForegroundReadiness.kt`.
- Android Auto and manifest: `AndroidManifest.xml`, `RideGetherNavigationScreen.kt`, `RideGetherVoiceReplyPrompt.kt`, and `RideGetherVoiceReplyReceiver.kt`.
- Dart recovery/lifecycle/projection: `main.dart`, `app_router.dart`, navigation session/screen files, ride-session controller/screen files, and ride-alert coordinator/platform/projection files.
- Regression coverage: native reducer/production-contract tests and Dart navigation, projection, coordinator, phone-integration, and ride-session tests.

No backend file changed, so backend tests were not rerun in this wave.

## Exact verification results

- Direct Dart formatter: `dart format --output=none --set-exit-if-changed lib test` — 78 files checked, 0 changed.
- Direct Flutter analyzer: `flutter_tools.snapshot analyze` — no issues (8.0 s final run).
- Focused Dart regression set during iteration — 76/76 passed; final projection regression — 10/10 passed.
- Full Flutter suite: 225/225 passed in 29 s on the final source.
- Native unit suite: `:app:testDebugUnitTest` — 31 tests, 0 failures, 0 errors, 0 skipped.
- Combined native/release gate with Android Studio JBR 25: `:app:testDebugUnitTest :app:processReleaseMainManifest :app:lintRelease :app:assembleRelease` — BUILD SUCCESSFUL in 7m31s, 632 tasks (52 executed, 580 up-to-date).
- `lintRelease` — 0 errors, 22 warnings. Warnings are existing/tooling or intentional checked-commit diagnostics: AGP/Kotlin and Gradle deprecations, SDK XML tool-version mismatch, launcher/resource suggestions, guarded API-30 diagnostics, AndroidX sample allowlist visibility, safe application-context singleton warning, and `commit()` recommendations that conflict with the durability requirement.
- Processed release manifest — Car API minimum 5 at application scope; zero service-scoped minimum nodes; alert service is non-exported with `location|mediaPlayback` types.
- Final direct arm64 Flutter release build: succeeded in 69.2 s; generated ignored `app-release.apk` is 64,315,441 bytes (61.3 MB).
- Full-range `git diff --check e0070f5..bc929d0` — clean.
- Final Git status before writing this report — clean; tracked-file scan found no APK, `.kotlin` cache, log, `local.properties`, or `secrets.properties`.

## Unresolved items and hardware-only limits

No numbered Critical, Important, or Minor finding remains open.

This machine cannot validate Android framework/host behavior that requires real Binder/Context integration. The installed JBR 25 triggers the previously documented Robolectric/ASM limitation, so framework glue is covered by pure seams, source contracts, the processed release manifest, lint, and release assembly. Hardware acceptance still must cover:

- API 24–37 service startup/restart, permission denial/revocation, screen-off operation, process recreation, notification actions, audio focus, volume/DND, simultaneous SOS, and chime suppression on physical phones.
- DHU and physical-head-unit discovery/host acceptance, repeated attach/detach, map marker replay, maneuver/ETA feed, alert advancement, direct Show rider, and voice reply/mark-as-read behavior.
- Two-device polling/Realtime loss and recovery, offline acknowledgement retry, and leave/end failure/success against the deployed backend.
- Supabase migration/function deployment, private broadcast authorization, Google Routes credentials/travel modes, release signing, and Play/Android Auto review. No deployment, publication, push, or secret access was performed.
