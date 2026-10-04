# Task 6 Review Record: Background Location Disclosure

Date: 2026-09-26
Status: Tasks 6-8 complete. Task 9 has not started.

Previous task evidence is in the [Task 5 review](2026-09-25-task-05-account-deletion-review.md); Task 3 and Task 4 reviews are linked from that record. The detailed per-task ledger is `.superpowers/sdd/2026-09-25-play-compliance-auth-deletion/progress.md` in this worktree (ignored by Git).

## Scope And Decisions

Task 6 places RideGether’s approved prominent disclosure after foreground location access and before an Android background-location request.

- `LocationPermissionService` now follows foreground request -> background status check -> disclosure if needed -> background request only if the disclosure callback returns true.
- Already-granted background access skips both disclosure and background request. Foreground denial exits before checking background status.
- `BackgroundLocationDisclosure.show(BuildContext)` displays the exact approved disclosure with Continue and Not now. System-back dismissal returns false.
- `false` maps to `LocationPermissionResult.cancelled`; a missing disclosure callback also fails closed to cancellation.
- `NavigationSessionController` maps cancellation to `NavigationStatus.permissionCancelled` and returns before initializing Google Navigation. Permission readiness remains false after cancellation/denial.
- `LiveNavigationScreen` supplies the dialog callback and offers a deliberate retry path. Its route safety snackbar is not shown after permission failure.
- Both live publisher start sites are gated on permission readiness; the group lifecycle stops when permission is cancelled or denied. No navigation or location publishing proceeds from Not now/back/denial.
- Only the approved copy appears in the disclosure; there is no account, sign-in, privacy, or deletion content mixed in.

## Files In Publish Commit

- `ridegether_v2/lib/features/navigation/presentation/background_location_disclosure.dart`
- `ridegether_v2/test/navigation/background_location_disclosure_test.dart`
- `ridegether_v2/lib/features/navigation/application/location_permission_service.dart`
- `ridegether_v2/lib/features/navigation/domain/navigation_status.dart`
- `ridegether_v2/lib/features/navigation/application/navigation_session_controller.dart`
- `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart`
- `ridegether_v2/test/navigation/location_permission_service_test.dart`
- `ridegether_v2/test/navigation/navigation_session_controller_test.dart`
- `ridegether_v2/test/navigation/live_navigation_screen_test.dart`
- `ridegether_v2/test/ride_alerts/phone_ride_alert_integration_test.dart`

## Verification Evidence

- RED: `flutter test test/navigation/location_permission_service_test.dart test/navigation/background_location_disclosure_test.dart test/navigation/navigation_session_controller_test.dart test/navigation/live_navigation_screen_test.dart` failed before implementation because the background status probe, disclosure callback, cancellation result, and widget were missing.
- Focused GREEN: same command passed, 44 tests.
- Required regression: `flutter test test/navigation test/ride_alerts/phone_ride_alert_integration_test.dart` passed, 65 tests.
- Scoped `flutter analyze` for the ten Task 6 files reported no issues.
- `dart format` ran on all ten Task 6 files.
- Copy scan confirmed one occurrence of the approved text in navigation code; no unrelated sign-in/privacy/account-deletion wording was added.
- Staging contained exactly the ten Task 6 files. `git diff --cached --check` passed; no credential/config files were staged.
- Gitleaks 8.30.1 scanned the staged diff via stdin with `--redact`; 32,985 bytes scanned, no leaks found.

## Publish Evidence

- Preflight publish clone was clean at Task 5 commit `a17593755d02322ebb04d4b04307b6931306a6f8` on `feat/live-rider-markers`.
- Source/publish SHA-256 hashes matched for all ten files after commit.
- Commit: `88f1427447c129f27284e21f9d1e9f8f4aac1ae5`
- Subject: `feat(android): disclose background location before permission`
- Publish clone is clean; `git diff HEAD^ HEAD --check` passed.

## Task 5 Pending And Preservation

- Task 5 still needs live browser validation: open both public URLs externally from Account on a device with a disposable test account and check the copy fallback.
- Task 5 still needs an end-to-end deletion run against a non-production test account covering pending/retry and complete/cache-clear/sign-out. No account was signed in on a device for this session; no live deletion request was made. Production deletion was not attempted.
- No deploy or production permission request was performed for Task 6. No reset, clean, restore, stash, or source-worktree commit was used; unrelated source changes remain preserved.
- Task 7 site evidence is recorded in `docs/2026-09-26-task-07-public-site-blocker.md`; Task 8 worksheet is `docs/play-console-1.0.0+21-compliance-worksheet.md`. Task 9 is next.
