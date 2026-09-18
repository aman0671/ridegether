# RideGether V2 — Stage 1 Work Summary

> Historical Stage 1 record. For the current deployed backend and Android Stage 2 status, see
> [android-live-progress.md](android-live-progress.md) and [next-steps.md](next-steps.md).

**Scope:** Everything done in this workspace from initial setup through a working local Android debug
build, implementing `docs/superpowers/plans/2026-09-13-ridegether-v2-stage-1-foundation.md`.
**Repo state:** local git repo only (no remote configured), branch `main`, 13 commits, working tree clean.
**Spec followed:** `docs/superpowers/specs/2026-09-13-ridegether-v2-design.md`.

---

## 1. Starting point

The workspace initially contained only planning documents (`docs/superpowers/plans/` and `docs/superpowers/specs/`) —
no existing Flutter app, no existing backend source, and no git repository. The design docs referenced
an "existing RideGether browser MVP" and "existing Supabase project" as prior art, but neither existed
inside this workspace.

## 2. Environment setup (in order encountered)

| Tool | Status found | Resolution |
| --- | --- | --- |
| git | present (2.55.0) | initialized a new repo (`git init`, branch renamed to `main`) |
| Flutter/Dart | missing | user installed manually (stable 3.47.4 / Dart 3.13.3) at `C:\Users\<local-user>\flutter` |
| Deno | missing | user installed via `irm https://deno.land/install.ps1 \| iex` → v2.9.6 |
| Android Studio / SDK | missing | user installed Android Studio; SDK landed at `C:\Users\<local-user>\AppData\Local\Android\sdk` |
| Android `cmdline-tools` + NDK `28.2.13676358` | missing after Android Studio's "Standard" install | added manually via Android Studio's SDK Manager GUI (its own CLI auto-installer crashes on Windows with `NTSTATUS 0xC0000409`) |

**Recurring gotcha:** newly-installed CLI tools (Flutter, Deno) don't appear in already-open terminal
sessions. Fix per session:
```powershell
$env:Path = [Environment]::GetEnvironmentVariable("PATH","Machine") + ";" + [Environment]::GetEnvironmentVariable("PATH","User")
```

**Corporate proxy** (`CORPORATE_PROXY`, from `$env:HTTP_PROXY`) blocks Gradle's own network
access unless configured in *two* places every time a fresh terminal builds Android:
- `~/.gradle/gradle.properties` (global, not committed) — `systemProp.http(s).proxyHost/proxyPort`, for
  the real Gradle daemon's dependency resolution.
- `$env:_JAVA_OPTIONS` — `-Dhttp(s).proxyHost/proxyPort` flags, because the Gradle *wrapper bootstrap*
  (which downloads the Gradle distribution on first run) is a tiny standalone JVM that does not read
  `gradle.properties` at all.
```powershell
$env:_JAVA_OPTIONS = "-Djava.net.preferIPv4Stack=true -Dhttp.proxyHost=CORPORATE_PROXY -Dhttp.proxyPort=912 -Dhttps.proxyHost=CORPORATE_PROXY -Dhttps.proxyPort=912"
```

iOS builds remain impossible on this Windows machine regardless of tooling — Xcode requires macOS (a
real Mac or a cloud macOS CI such as Codemagic).

## 3. Stage 1 implementation — task by task

All 10 tasks from the Stage 1 plan were implemented with TDD (failing test → minimal implementation →
passing test → commit). Project lives in `ridegether_v2/` at the workspace root, alongside `docs/`.

| Task | What | Commit |
| --- | --- | --- |
| 1 | `flutter create` scaffold (Android/iOS only — desktop/web platform folders removed), pinned deps (`google_navigation_flutter 0.11.0`, `go_router 18.0.1`, `supabase_flutter 2.17.2`), Android `applicationId=app.ridegether.mobile`/`minSdk=24`, iOS bundle id/`IPHONEOS_DEPLOYMENT_TARGET=16.0`, smoke test | `4bfecf2` |
| 2 | Anonymous Supabase auth bootstrap (`AuthClient` interface + `SupabaseAuthClient` adapter) | `19950e5` |
| 3 | `ride_routes` canonical-route migration (per plan, verbatim) | `23b0b8c` |
| 4 | Google Places/Routes API helpers for the Edge Function (`route_helpers.ts`), fully dependency-injected for zero-permission Deno tests | `65622dd` |
| 5 | `ride-api` Edge Function route-selection actions + a **reconstructed baseline schema** (see §4) | `9a22989` |
| 6 | Domain models (`Ride`, `RideMember`, `CanonicalRoute`, `RouteCandidate`) + typed `RideApi` client | `109c76c` |
| 7 | `RideSessionController` state machine (idle/loading/waitingRoom/activeRide/error), late-join routing | `265e07a` |
| 8 | Home/Create/Join/RouteChoice/WaitingRoom screens + `AppRouter` | `51afc69` |
| 9 | Mobile Google Maps key plumbing (Secrets Gradle Plugin, manifest placeholder, iOS xcconfig) — local parts only | `8dacd63` |
| 10 | Automated verification (`flutter analyze`, `flutter test`, `deno test` all green) + checklist doc | `9a8ce26` |

Additional docs commits: `72c4d5b` (next-steps record), `5b69881` (flagged likely-real credentials
found embedded in the plan text), `da58048` (Android build fixes, see §5).

**Test results throughout:** 23 Flutter tests + 23 Deno tests, all passing; `flutter analyze` clean.

## 4. Architecture decisions worth knowing

- **No DI package** (no provider/riverpod). `AppRouter` (`lib/core/navigation/app_router.dart`) owns a
  single app-wide `RideSessionController`, constructed once and closed over by every route.
- **Everything network-facing is injectable**: `AuthClient`/`SupabaseAuthClient`,
  `RideApiClient`/`SupabaseRideApiClient` — an interface + real adapter + fake-in-tests pattern used
  consistently instead of mocking `supabase_flutter` directly.
- **Dart 3 records**, not new files, for ad-hoc shapes (`RideState`, `CreatedRide`, `PlaceSuggestion`,
  `PlaceDetails`) — keeps to the plan's locked file list. Record literal syntax is `(key: value)`, not
  `('key': value)` (the latter is a Map literal and a compile error).
- **`google_navigation_flutter` isolated to one file** (`route_choice_screen.dart`), using the plain
  `GoogleMapsMapView` (not the navigation/guidance view — that's Stage 2). Polyline decoding is a
  hand-written standard-algorithm function (the package has no decoder helper).
- **`RideSessionController` bug pattern to avoid**: any fetch-then-update method must capture
  `final previous = _state;` *before* setting a `loading` state, or the previous payload
  (`activeRoute`/`members`) gets wiped. Centralized in a `_run(action)` helper.
- **iOS uses Swift Package Manager, not CocoaPods** — `google_navigation_flutter` requires SPM; there is
  no `ios/Podfile`. iOS deployment target lives in `project.pbxproj`.
- **Android needs core library desugaring** (`isCoreLibraryDesugaringEnabled` +
  `desugar_jdk_libs_nio`) because `minSdk` 24 is below API 34, a real requirement of
  `google_navigation_flutter`.

### Backend is a reconstruction — important caveat

The real `ride-api` Edge Function and Supabase schema were never present in this workspace (confirmed
by grepping every doc — this is a planning pack only). Per explicit direction, the backend was
**reconstructed** from the design spec (Section 13-14):
- `supabase/migrations/20260901_baseline_schema_reconstructed.sql` — `rides`/`ride_members`/
  `ride_access`/`last_locations`/`ride_events`, headed with a comment marking it a reconstruction.
- `supabase/migrations/20260913_ride_routes.sql` — the actual Stage 1 deliverable, taken verbatim from
  the plan.
- `supabase/functions/ride-api/index.ts` — a pure, fully dependency-injected `handleRideApiAction`
  dispatcher (actions: `create`, `preview`, `join`, `state`, `route_options`, `select_route`, `start`,
  `place_search`, `place_details`) plus a real Supabase-backed `Deno.serve` wrapper, guarded by
  `if (import.meta.main)` so importing it for tests never starts a server.

**This has NOT been reconciled against the real, live Supabase project** (`gzwvfaopdrkhfjopblnu.supabase.co`,
confirmed live/production by the user) and **must not be deployed as-is** — the real schema/function
may differ, and overwriting the real `ride-api` could break the live browser MVP.

## 5. Android build — issues hit and fixed (commit `da58048`)

Getting `flutter build apk --debug` to succeed took five real fixes:

1. **Corporate proxy blocked the Gradle wrapper download** — fixed as described in §2.
2. **`cmdline-tools` + NDK `28.2.13676358` missing**, and Android Studio's own CLI auto-installer
   crashes on Windows mid-build — installed both manually via the SDK Manager GUI first.
3. **Secrets Gradle Plugin silently failed** to inject the `MAPS_API_KEY` manifest placeholder against
   this AGP 9.1.0/Gradle 9.3.1 combo — replaced with a direct Kotlin `Properties()` read of
   `secrets.properties`/`local.defaults.properties` in `android/app/build.gradle.kts`. (Needed an
   explicit `import java.util.Properties` — the fully-qualified `java.util.Properties()` fails because
   AGP's Kotlin DSL binds `java` to a build-script extension in that context, not the JDK package.)
4. **`google_navigation_flutter` 0.11.0 hardcodes `compileSdk = 35`** in its own build file, but its
   transitive dependency `flutter_plugin_android_lifecycle` (latest, 2.0.35) requires `compileSdk` 36+.
   Fixed with `dependency_overrides: flutter_plugin_android_lifecycle: 2.0.26` in `pubspec.yaml` (the
   last version still targeting a fixed `compileSdk 35`), plus explicitly pinning our own app's
   `compileSdk = 36`.
5. **Cronet namespace clash** — the Navigation SDK transitively pulls three `org.chromium.net` Cronet
   artifacts sharing one AGP namespace, which this AGP version rejects. Excluded the whole group
   (`configurations.all { exclude(group = "org.chromium.net") }`) since the app's own networking
   doesn't use Cronet.

**Result:** `app-debug.apk` (~199MB) builds successfully at
`ridegether_v2/build/app/outputs/flutter-apk/app-debug.apk`. It has **not** been run on a device yet,
and will currently crash on launch — there is no real Supabase/Google Maps configuration wired in yet
(`AppConfig.validate()` throws without real `--dart-define` values, and `secrets.properties` still only
has a placeholder key).

## 6. Current status

- ✅ All Stage 1 code, tests, migrations, and Edge Function source written and committed locally.
- ✅ Android toolchain fully working (`flutter doctor` green); a debug APK builds successfully.
- ❌ Nothing has been applied/deployed to the real Supabase project or Google Cloud project.
- ❌ No app has been installed/run on a real device or emulator yet.
- ❌ iOS is entirely unbuilt (no Mac/cloud CI set up yet).

## 7. What's left (see `docs/next-steps.md` for the detailed, step-by-step version)

1. **Reconcile the reconstructed backend** against the real live Supabase project — still waiting on:
   a read-only `information_schema.columns` query result, and the real `ride-api` function source (or
   confirmation it doesn't exist yet).
2. **Apply the migrations** to the real Supabase project — remote change, needs explicit approval.
3. **Deploy `ride-api`** for real, with `GOOGLE_WEB_SERVICES_API_KEY` set as a function secret — remote
   change, needs explicit approval.
4. **Install the Supabase CLI** (not installed yet) to actually perform 2 and 3 —
   `irm get.scoop.sh | iex` then `scoop bucket add supabase ...` / `scoop install supabase`.
5. **Google Cloud Console**: enable Navigation SDK + Maps SDK (Android/iOS), create the two
   API-restricted keys — remote change, needs explicit approval.
6. **Run the app on a real device/emulator** with real `--dart-define` values and a real
   `secrets.properties`, then work through the manual sections of `docs/testing/stage-1-checklist.md`.
7. **iOS**: get access to a Mac or a cloud macOS CI before any iOS build/testing can start.
8. Only after Stage 1 is fully verified end-to-end: move on to Stage 2
   (`docs/superpowers/plans/2026-09-13-ridegether-v2-stage-2-navigation.md` — embedded turn-by-turn
   navigation, late join into active navigation, off-route rejoin).

## 8. Full commit history (oldest → newest)

```
4bfecf2  feat: scaffold RideGether Flutter app
19950e5  feat: bootstrap anonymous Supabase sessions
23b0b8c  feat: add versioned canonical ride routes
65622dd  feat: add server-side Google place and route helpers
9a22989  feat: support canonical route selection in ride api
109c76c  feat: add typed ride api client
265e07a  feat: add ride session state machine
51afc69  feat: add create join route selection and waiting room
8dacd63  chore: configure mobile Google Maps credentials
9a8ce26  test: verify stage 1 cross-platform ride flow
72c4d5b  docs: record next steps after stage 1
5b69881  docs: flag likely-real credentials embedded in the stage 1 plan
da58048  fix: get the Android debug build working end-to-end
```

## 9. Key file reference

```
ridegether_v2/
  lib/
    app.dart                                  # MaterialApp.router wrapper
    main.dart                                  # Supabase.initialize + RideApi/AppRouter wiring
    config/app_config.dart                     # reads --dart-define values only, no secrets
    core/api/api_failure.dart                  # backend error code -> friendly message
    core/navigation/app_router.dart            # single GoRouter + shared RideSessionController
    features/auth/auth_bootstrap.dart          # anonymous Supabase auth
    features/rides/
      domain/{ride,ride_member,canonical_route,route_candidate}.dart
      data/ride_api.dart                       # typed Supabase Functions client
      application/ride_session_controller.dart # state machine
      presentation/{home,create_ride,join_ride,route_choice,waiting_room}_screen.dart
  test/                                        # 23 tests, mirrors lib/ structure
  android/                                     # applicationId app.ridegether.mobile, minSdk 24
  ios/                                         # bundle id app.ridegether.mobile, iOS 16.0, SPM
  supabase/
    migrations/
      20260901_baseline_schema_reconstructed.sql
      20260913_ride_routes.sql
    functions/ride-api/{index.ts,route_helpers.ts,*_test.ts}
  docs/testing/stage-1-checklist.md
docs/
  superpowers/{plans,specs}/                   # original planning pack (read-only reference)
  next-steps.md                                # detailed remaining-steps runbook
  stage1-summary.md                            # this file
```
