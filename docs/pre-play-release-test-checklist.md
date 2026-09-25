# RideGether pre-Play release test checklist

Plan: `docs/superpowers/plans/2026-09-22-pre-play-release-readiness.md`

This checklist separates automated evidence from checks that require two physical
devices or Android Auto. Navigation audio follows the final product decision: a
new ride always starts muted, an unmute applies only to that ride, and no audio
choice is saved for a later ride or app launch.

| Area | Scenario | Phone A | Phone B | Android Auto | Result | Evidence |
|---|---|---|---|---|---|---|
| Opening | Natural cold launch completes once | Required | — | — | Pending device test | — |
| Opening | Touch anywhere while loading or playing skips once, with no visible skip hint | Required | — | — | Automated pass; device pending | Opening widget tests |
| Opening | Static fallback remains tappable | Required | — | — | Automated pass; device pending | Opening widget tests |
| Places | Short origin and destination queries rank results near the current rider without excluding a specific remote result | Required | — | — | Automated pass; live backend/device pending | Flutter Places and Edge Function tests |
| Waiting Room | Every active rider appears by name only | Leader | Member | — | Automated pass; device pending | Waiting Room widget/controller tests |
| Waiting Room | Copy code pastes the exact value for leader and member | Leader | Member | — | Automated pass; device pending | Waiting Room clipboard tests |
| Waiting Room | Only the leader can choose another route | Leader | Member | — | Automated pass; device pending | Waiting Room role tests |
| Waiting Room | Leaving route choice unchanged preserves the prior route and mode | Leader | Observe | — | Automated pass; device pending | Route-preservation tests |
| Route mode | Motorcycle and Car selections use the chosen mode for route choice and navigation | Leader | Observe | Observe | Pending device test | — |
| Navigation audio | Every new ride starts muted; rider may unmute for that ride | Required | Required | Observe | Automated pass; device pending | Navigation session and screen tests |
| Navigation audio | Retry, rejoin, canonical-route resume, background/resume, and Android Auto keep the current ride choice | Required | Required | Required | Automated partial; device pending | Navigation controller and Android Auto projection tests |
| Alert audio | Navigation mute does not mute Message or SOS; SOS continues until acknowledged | Trigger/receive | Trigger/receive | Observe | Automated pass; device pending | Phone ride-alert integration tests |
| GPS | Initial no-fix state shows `Searching for GPS…` without stopping navigation | Required | — | Observe | Automated pass; device pending | Navigation screen tests |
| GPS | Temporary GPS loss shows a persistent nonfatal banner and keeps ride controls active | Required | — | Observe | Automated pass; device pending | Navigation controller/screen tests |
| GPS | Disabled device location exposes `Open location settings`; recovery clears the banner | Required | — | Observe | Automated pass; device pending | Navigation screen tests |
| GPS + SOS | GPS loss/recovery does not stop an active SOS alarm or change Message sound behavior | Receive | Trigger | Observe | Automated pass; device pending | Phone ride-alert integration tests |
| Group ride | Rider markers, join code, Message/Break, SOS acknowledgement, leave, and end ride have no regressions | Required | Required | Observe | Automated partial; device pending | Full Flutter suite |
| Android Auto | Mute/unmute converges with phone; navigation, rider markers, Message, SOS, and End navigation remain correct | Observe | — | Required | Pending DHU/device test | `docs/android-auto-test-checklist.md` |
| Android Auto install source | Real head unit discovers the navigation app only from a Play trusted source; notification-only surface is not counted as app discovery | Observe | — | Required | Root cause identified; Play internal build pending | Official Android for Cars testing guidance |
| Tablet | Visual layout review on Galaxy tablet | — | — | — | Deferred | Requested for later |
| Backend | Deploy only `ride-api-v2` with JWT verification and smoke-test live autocomplete bias | — | — | — | Automated local database/Edge tests pass; production deployment pending | Tasks 1-2 pgTAP and Deno evidence in the compliance progress ledger |
| Release APK | Build diagnostic release APK and record SHA-256 | Installed and launched | — | — | Pass on Phone A | ARM64 APK installed with app data preserved; process/activity remained running |
| Play gate | Closed-app/background SOS delivery and notification-policy design | Required | Required | Observe | Pending separate Play project | — |
| Play gate | Upload keystore, release signing, Play App Signing, and Google-key certificate fingerprints | — | — | — | Pending separate Play project | — |
| Play gate | Target API 36, signed AAB, privacy/Data safety, permissions, listing assets, internal test, and pre-launch report | — | — | Required | Pending separate Play project | — |

## Automated verification record

| Check | Result | Evidence |
|---|---|---|
| Focused GPS/navigation/alert tests | Pass, 41 tests | `flutter test --no-pub test/navigation/navigation_session_controller_test.dart test/navigation/live_navigation_screen_test.dart test/ride_alerts/phone_ride_alert_integration_test.dart` |
| Full Flutter tests | Pass, 263 tests | `flutter test --no-pub --reporter compact` |
| Dart formatter | Environment tool stalled with no output after stale analyzer processes were removed | Source compilation and `git diff --check` used as partial evidence; rerun before Play release |
| Flutter analyzer | Environment tool stalled with no output | Rerun before Play release |
| Deno formatting/tests | Pass, 5 files formatted and 85 tests passed | `deno fmt --check supabase/functions/ride-api-v2`; `deno test supabase/functions/ride-api-v2 --allow-env` |
| Native Android app tests/lint | Pass | JDK 21; `gradlew :app:testDebugUnitTest :app:lintRelease --no-daemon`; 526 tasks, build successful |
| Full Gradle multi-project unit task | Third-party plugin self-test fails under JDK 21/25 | `flutter_plugin_android_lifecycle` Mockito instrumentation failure; app-scoped tests pass |
| Release APK/hash | Pass | `scripts/build-android.ps1 -Mode release`; hashes below |
| Git whitespace check | Pass | `git diff --check` |

Tool versions: Flutter 3.47.4, Dart 3.13.3, Deno 2.9.6, Gradle 9.3.1,
Temurin JDK 21.0.12.1.

| APK | Bytes | SHA-256 |
|---|---:|---|
| `app-arm64-v8a-release.apk` | 48,188,101 | `40D9A16D65C6E79F98F48A8265616C8347F54B90A111CF8163502AC796B1EAAA` |
| `app-armeabi-v7a-release.apk` | 42,748,433 | `C125D9466180342B1B64C3F440F9F9148FB747B8CFBA6CCD3EE6BB0B4BC3B1BA` |
| `app-x86_64-release.apk` | 50,208,929 | `C1F8E1A7666EA3D89B71D0964599A342E236917EAE380139AA05F36ED9022EA4` |
| `app-release.apk` | 64,315,441 | `B7A53CB8EDDF1473D78A404E6EBBEF456A7A7DB42EB3AFAD1F61A1B06CC334F0` |

The current Supabase breaking-change feed was reviewed on 2026-09-22. None
blocks the Edge Function design. Local database and Edge tests have passed for
Tasks 1-2; production deployment remains pending and no project or alternate
credentials were guessed.

## Play Compliance Worksheet (2026-09-26)

The local implementation and operator evidence are summarized in
[`play-console-1.0.0+21-compliance-worksheet.md`](play-console-1.0.0+21-compliance-worksheet.md).
This worksheet is not evidence of production deployment, Play Console entry,
submission, review, or rollout.

| Compliance item | Implemented code evidence | Operator status |
|---|---|---|
| Privacy policy | Local static `/privacy` page names RideGether, Ayushman Priyadarshi, and `ayushmanintel@gmail.com`; captures location, sharing, providers, retention, deletion, cleanup retries, and security | Production website deployment and Play URL entry unchecked |
| Account deletion | Local `/delete-account` request form, ownership-verification language, non-terminal confirmation page, and in-app Account deletion flow; complete/pending behavior tested | Production deploy/form registration, Play URL entry, and live test-account deletion unchecked |
| Background Location | Foreground-first permission flow, pre-prompt disclosure, Continue/Not now/back/denial behavior, and no-start cancellation tests pass | Play declaration, video capture/upload, physical runtime prompt, and Play-installed background ride test unchecked |
| Data Safety | Worksheet has field-by-field audit for all required data categories and SDK/provider follow-up questions | Production SDK audit and Play form submission unchecked |
| Video | Declared feature is active-ride live location and safety updates; target maximum is 30 seconds | Recording and upload unchecked |

### Required Operator Gates

- [ ] Deploy the reviewed site to Netlify preview, verify root/query-share behavior, policy pages, form POST, and request confirmation; do not deploy production before preview approval.
- [ ] Deploy the accepted site to production and verify public URLs and Netlify Forms registration.
- [ ] Enter the privacy-policy URL: `https://ridegether.netlify.app/privacy`.
- [ ] Enter the account-deletion URL separately: `https://ridegether.netlify.app/delete-account`.
- [ ] Complete and submit Data Safety after the bundled SDK/provider audit.
- [ ] Complete the Background Location Permissions Declaration and upload the video (target maximum: 30 seconds).
- [ ] Grant internal tester access and validate the Play-installed build; Play review remains pending.
- [ ] Keep Android Auto template changes blocked until a Play-installed real-vehicle test; keep the iOS CI workflow proposal-only and CarPlay deferred.
