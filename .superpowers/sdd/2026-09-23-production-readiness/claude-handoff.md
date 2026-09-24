# Claude handoff — RideGether production readiness

## Start here

Work from this exact checkout:

- Worktree: `C:\Users\<local-user>\Downloads\RideGether_V2_Planning_Pack\.worktrees\live-rider-markers`
- Branch: `feat/live-rider-markers`
- Current committed HEAD at handoff: `de3dd85 docs: identify Android Auto trusted-install gate`
- Flutter app directory: `ridegether_v2`
- Android package: `app.ridegether.mobile`

Read the complete owner-approved production task in:

`.superpowers/sdd/2026-09-23-production-readiness/production-plan.md`

Execute **Phase 1 only**. It is an audit. Do not modify application, backend,
Android, Gradle, manifest, migration, configuration, or test code. Return only:

1. PASS/WARN/FAIL table
2. critical/high issues
3. files involved
4. recommended next phase

Then stop and wait for approval. Do not begin Phase 2.

## Critical working-tree warning

The tree is intentionally dirty with substantial completed work that has not
yet been committed. Do not reset, clean, checkout over, reformat, or recreate
it. Inspect it as the release candidate. Do not assume `HEAD` represents the
current app.

Current source changes cover:

- active-ride chat history and rejoin restoration
- deletion of group messages when a ride ends
- Android Auto message history and standard Back navigation
- Android Auto navigation-audio state synchronization and icons
- phone/Android Auto end-navigation integration work
- transient ride-alert refresh containment
- preset-message ASCII hyphen repair
- removal of stale phone error banners caused by background refresh and cold
  active-ride recovery
- retry behavior when an Android Auto custom message event is rejected during
  host attach/detach
- an attempted Android Auto instant-message car-screen toast (still unresolved;
  see below)

Relevant modified/untracked source is visible via `git status --short`. The
most important paths are:

- `ridegether_v2/lib/features/rides/application/ride_session_controller.dart`
- `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart`
- `ridegether_v2/lib/features/ride_alerts/application/ride_alert_coordinator.dart`
- `ridegether_v2/lib/features/ride_alerts/infrastructure/android_auto_ride_projection.dart`
- `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherNavigationScreen.kt`
- `ridegether_v2/android/app/src/main/kotlin/app/ridegether/ridegether_v2/auto/RideGetherMessageScreen.kt`
- `ridegether_v2/supabase/functions/ride-api-v2/handler.ts`
- `ridegether_v2/supabase/migrations/20260923000000_discard_ride_messages_on_end.sql`
- associated focused tests under `ridegether_v2/test/` and
  `ridegether_v2/android/app/src/test/`

There are many untracked `dhu-*.png`, `phone-*.png`, and one XML UI dump from
manual debugging. They are evidence artifacts, not app inputs. Do not audit
them as product source and do not add them to a release commit by accident.

## What is verified now

- Phone chat history works during an active ride.
- A rider who leaves and rejoins the active ride receives the history.
- Messages are discarded when the ride ends.
- Android Auto Messages screen shows history and its standard Back action works.
- Navigation mute/unmute synchronization was manually validated between phone
  and Android Auto before the latest work.
- The generic phone banner had two independent causes:
  1. transient active-ride polling failures stored in session state; and
  2. failed cold recovery of an old native ride identity contaminating the
     Create Ride form.
  Both paths now return to a usable state without an unrelated persistent
  banner. A real-phone screenshot/accessibility check after reinstall confirmed
  the Create Ride banner was absent.
- `ride-api-v2` source uses `GOOGLE_WEB_SERVICES_API_KEY` from Supabase secrets.
  Never hardcode or print this value.
- The message-retention migration was applied and `ride-api-v2` was deployed as
  version 11 earlier in this work.

Latest verification evidence:

- Full Flutter suite passed at **268 tests** immediately before the final
  cold-recovery and car-toast changes.
- `ride_session_controller_test.dart`: **7/7 passed** after both banner fixes.
- `android_auto_ride_projection_test.dart`: focused projection suite passed,
  including failed-send retry.
- `RideAlertProductionContractTest`: **13/13 passed** after the car-toast change.
- Debug APK built successfully with the required local build script and was
  installed with `adb install -r`.
- `git diff --check` passed before the last tiny native/test edits; recheck it
  during the read-only audit without altering line endings.

Do not claim a final full-regression pass for the current dirty tree until a new
full suite is run at the production-plan phase that calls for it.

## Known unresolved issue — do not rediscover or misreport

Android Auto instant messages are **still not visible over the navigation map**.
The user can open Messages and see the history, so backend delivery, active-ride
state, and history synchronization work.

Attempts already made:

1. Native `AppManager.showAlert(Alert)` from the `showMessage` custom event.
2. Mark a message projected only after a successful Flutter-to-car send, so an
   attach/detach rejection can retry.
3. Replace the ordinary-message `Alert` with native
   `AppManager.showToast("sender: text", Toast.LENGTH_LONG)` because the
   NavigationTemplate is refreshed frequently.

The third attempt was built and installed, and the user still reported no
instant overlay. Leave this issue recorded; the owner explicitly said to leave
it for now. Do not restart Android Auto debugging during Phase 1 unless needed
only to classify the release risk. Android Auto history remains functional.

Useful prior observation: device logs showed the host receiving a new
`NavigationTemplate` roughly every 1.3 seconds, but no useful host error for the
ordinary message overlay. This may be a custom-event delivery/current-screen
issue rather than message data or history synchronization.

## Current services and architecture facts

- Supabase project and Google APIs are already configured.
- Google APIs enabled: Maps SDK for Android, Navigation SDK for Android, Places
  API (New), Routes API.
- Android key is Android-restricted to package `app.ridegether.mobile` and the
  configured signing SHA-1. Routes API is intentionally absent from this key.
- Backend key is restricted to Places API (New) and Routes API and is stored as
  Supabase secret `GOOGLE_WEB_SERVICES_API_KEY`.
- Production mobile function name is `ride-api-v2`.
- The older `ride-api` still exists in Supabase; retirement is explicitly a
  later production-plan phase and must not happen during Phase 1.

## Environment

- Flutter `3.47.4`
- Dart `3.13.3`
- Java `21.0.12` Eclipse Adoptium
- Android build must use:
  `powershell -ExecutionPolicy Bypass -File scripts/build-android.ps1 -Mode debug|release`
- Local runtime config: `ridegether_v2/config/android.local.json` (git ignored).
  Never print its values.
- Android map key input: `ridegether_v2/android/app/secrets.properties` (local;
  never print its value).
- Connected test phone used in this session: `<android-device-serial>`, Huawei DUK-L09,
  Android 9/API 28.
- DHU executable:
  `C:\Users\<local-user>\AppData\Local\Android\Sdk\extras\google\auto\desktop-head-unit.exe`
- Java/Gradle may inherit the corporate proxy. Prefer the existing build script
  instead of reconstructing proxy flags.

## Phase 1 efficiency rules

- Do not rescan the whole repository.
- Start with exact release-critical files: `pubspec.yaml`, Android app Gradle,
  root/settings Gradle as needed, `AndroidManifest.xml`, car app XML/manifest
  declarations, build script, `.gitignore`, config templates, and release docs.
- Use targeted `rg` searches for secret names and credential file extensions.
- The production plan explicitly requires relevant Git-history secret scanning;
  perform that narrowly without printing matched values.
- Do not open or print local secret files. Verify presence/restriction wiring by
  filename/property name and report manual console verification where code
  cannot prove cloud-side restrictions.
- Do not run builds, modify code, deploy Supabase, alter Google Cloud, generate
  an AAB, or publish during Phase 1.
- Treat Flutter APK/client claims as untrusted in later phases, but do not begin
  backend changes until Phase 2 is approved.

## Prior handoffs

These contain historical implementation detail and should not be reread unless
a specific Phase 1 question requires them:

- `.superpowers/sdd/2026-09-21-android-auto-ride-alerts/codex-handoff.md`
- `.superpowers/sdd/2026-09-22-visual-theme/codex-handoff.md`

This production handoff supersedes their old HEAD, clean-tree, test-count, and
scope statements.
