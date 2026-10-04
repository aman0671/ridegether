# Task 5 Review Record: Account Screen And Deletion

Date: 2026-09-25
Status: Tasks 5-8 complete. Task 9 has not started.

Earlier implementation and evidence are recorded in the [Task 3 review](2026-09-25-task-03-account-linking-review.md) and [Task 4 review](2026-09-25-task-04-sign-in-prompt-review.md). The detailed per-task ledger is `.superpowers/sdd/2026-09-25-play-compliance-auth-deletion/progress.md` in this worktree (ignored by Git).

## Scope And Decisions

Task 5 adds an Account screen for account linking, public policy access, and deliberate account deletion. Leave Ride and End Ride remain distinct and do not offer account deletion.

- `RideApi.deleteAccount({required bool endLedRides})` sends exactly `{action: delete_account, endLedRides: <bool>}` and returns typed `complete` or `pending`. An unknown response is an `ApiFailure`, never success.
- `/account` is reachable through the Home Account icon. Deletion controls exist only in Account. Anonymous users retain the Task 3 Google/email link actions.
- Privacy Policy opens `https://ridegether.netlify.app/privacy`; account deletion help opens `https://ridegether.netlify.app/delete-account`. Both use `LaunchMode.externalApplication`. A failed launch shows the full selectable URL and a Copy link action.
- Deletion requires a deliberate confirmation. A leader in a waiting/active ride sees `End ride and delete account` and submits `endLedRides: true`; an active rider is told they will leave and their account data will be deleted and submits `false`; no-ride deletion submits `false`.
- A `pending` response remains on Account, claims no completion, and offers retry with the same `endLedRides` value. Only `complete` clears selected/avatar/session caches, best-effort ends active Android alert state, signs out locally through Task 3 `AccountController`, and returns home.
- AppRouter resets/disposes the prior in-memory ride session after terminal deletion so stale active-ride state does not remain after sign-out.
- Live Leave/End dialogs were not changed. Their widget regressions explicitly assert absence of both `Delete account` and `delete your account` wording.
- `url_launcher` was already locked transitively. Compared with Task 4 publish, Task 5 only adds `url_launcher: ^6.3.2` directly and changes its lock classification; no versions or unrelated dependencies changed.

## Files In Publish Commit

- `ridegether_v2/lib/features/account/presentation/account_screen.dart`
- `ridegether_v2/test/account/account_screen_test.dart`
- `ridegether_v2/lib/features/rides/data/ride_api.dart`
- `ridegether_v2/test/rides/ride_api_test.dart`
- `ridegether_v2/lib/core/navigation/app_router.dart`
- `ridegether_v2/lib/features/rides/presentation/home_screen.dart`
- `ridegether_v2/test/rides/live_ui_test.dart`
- `ridegether_v2/pubspec.yaml`
- `ridegether_v2/pubspec.lock`

## Verification Evidence

- RED: `flutter test test/account/account_screen_test.dart test/rides/ride_api_test.dart test/rides/live_ui_test.dart` failed before implementation because AccountScreen and `RideApi.deleteAccount` were missing. The new live dialog regressions initially exposed malformed test route geometry; fixtures were corrected to the existing valid `???_pR` polyline.
- Focused API: `flutter test test/rides/ride_api_test.dart` passed, 20 tests.
- Final regression: `flutter test test/account test/rides/ride_api_test.dart test/rides/live_ui_test.dart test/rides/ride_flow_widget_test.dart test/app_smoke_test.dart` passed, 75 tests.
- Static analysis: `flutter analyze lib/core/navigation/app_router.dart lib/features/account lib/features/rides/data/ride_api.dart lib/features/rides/presentation/home_screen.dart test/account test/rides/ride_api_test.dart test/rides/live_ui_test.dart` -> no issues found.
- Formatting: `dart format` ran on all seven changed Dart files.
- The staged file list was checked against the nine-file allowlist. `git diff --cached --check` passed; no credential/config files were staged.
- Gitleaks 8.30.1 scanned the staged diff via stdin with `--redact`; 41,334 bytes scanned, no leaks found.

## Publish Evidence

- Preflight `.security-staging/publish` was clean at Task 4 commit `73042fa7c1f8ea976664d8848a5d6cc5a9492a56` on `feat/live-rider-markers`.
- Source/publish SHA-256 hashes matched for all nine files after commit.
- Commit: `a17593755d02322ebb04d4b04307b6931306a6f8`
- Subject: `feat(account): add privacy and account deletion controls`
- Publish clone is clean; `git diff HEAD^ HEAD --check` passed.

## Preservation And Review Limits

- No reset, clean, restore, stash, or source-worktree commit was used. Unrelated intentional source changes remain preserved.
- Tests use a fake API/account repository and injected URL launcher. No live account deletion, live browser launch, or Supabase provider integration was performed.
- Pending Task 5 live validation: launch both public URLs from the Account screen on a device with a disposable/test account and verify they open externally (including copyable fallback when unavailable); exercise deletion against a non-production test account and verify both `pending` retry and `complete` cleanup/sign-out end to end.
- No device account was signed in for this session. Do not attempt production account deletion; no live deletion request has been made.
- No public-site deployment, production deletion, or dashboard configuration occurred. Production URL entry and Play configuration remain external Task 10 gates.
- Task 6 disclosure evidence is recorded in `docs/2026-09-26-task-06-background-location-review.md`; Task 7 site evidence is recorded in `docs/2026-09-26-task-07-public-site-blocker.md`; Task 8 worksheet is `docs/play-console-1.0.0+21-compliance-worksheet.md`. Task 9 is next. Pending live Task 5 browser/deletion checks above remain outstanding.
