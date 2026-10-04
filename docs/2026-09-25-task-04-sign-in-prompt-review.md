# Task 4 Review Record: Restrained Account Prompt

Date: 2026-09-25
Status: Tasks 4-8 complete. Task 9 has not started.

Previous task evidence is in [Task 3 Review Record](2026-09-25-task-03-account-linking-review.md). The detailed per-task ledger is `.superpowers/sdd/2026-09-25-play-compliance-auth-deletion/progress.md` in this worktree (ignored by Git).

## Scope And Decisions

Task 4 adds one quiet, dismissible account-linking card to the home screen for anonymous users. It does not interrupt ride or safety flows. The card is non-modal, and email entry is inline.

- `shared_preferences` is used to persist the suppression deadline under `account_prompt_suppressed_until_v1` as UTC epoch milliseconds.
- `SignInPromptController` injects a clock/store for deterministic policy tests. It permits one display per controller/app-process instance, suppresses through the exact 14-day deadline, allows a fresh app session to show after the deadline, and hides after observing a linked account.
- Approved copy is exactly `Secure your account` and `Sign in to keep access if you reinstall RideGether or change phones.`
- Google and email actions use the Task 3 `AccountController` and callback `app.ridegether.mobile://login-callback`. Close persists a new 14-day deadline.
- The card is constructed only for the `/` HomeScreen route. `AppRouter` leaves Create, Join, waiting, route-choice, and live ride routes without prompt dependencies. The approved sign-in copy is present only in the account prompt component.
- Task 4's file list omitted startup wiring. The user explicitly approved adding `ridegether_v2/lib/main.dart` so the existing app-wide `AccountController` and persistent prompt controller are passed through `AppRouter`.
- Source/publish comparison showed the dependency delta was only `shared_preferences: ^2.5.5` and the corresponding lock classification; no package versions or unrelated dependency entries changed.

## Files In Publish Commit

- `ridegether_v2/lib/features/account/application/sign_in_prompt_controller.dart`
- `ridegether_v2/lib/features/account/data/sign_in_prompt_store.dart`
- `ridegether_v2/lib/features/account/presentation/sign_in_prompt_card.dart`
- `ridegether_v2/test/account/sign_in_prompt_controller_test.dart`
- `ridegether_v2/test/account/sign_in_prompt_card_test.dart`
- `ridegether_v2/lib/features/rides/presentation/home_screen.dart`
- `ridegether_v2/lib/core/navigation/app_router.dart`
- `ridegether_v2/pubspec.yaml`
- `ridegether_v2/pubspec.lock`
- `ridegether_v2/lib/main.dart` (additional approved integration file)

## Verification Evidence

- RED: `flutter test test/account/sign_in_prompt_controller_test.dart test/account/sign_in_prompt_card_test.dart` failed before implementation because the prompt controller/store and AppRouter injection were absent.
- Focused GREEN: same command passed, 6 tests.
- Required regression: `flutter test test/account test/rides/ride_flow_widget_test.dart test/app_smoke_test.dart` passed, 21 tests.
- Static analysis: `flutter analyze lib/main.dart lib/core/navigation/app_router.dart lib/features/account lib/features/rides/presentation/home_screen.dart` -> no issues found.
- Formatting: `dart format` ran for all eight touched Dart files.
- Text scope scan found the approved prompt copy/reminder wording only in `SignInPromptCard`; it was not introduced in navigation/ride features.
- Staged path check contained exactly the ten files above. `git diff --cached --check` passed and no credential/config files were staged.
- Gitleaks 8.30.1 scanned the staged diff via stdin with `--redact`; 27,441 bytes were scanned and no leaks were found.

## Publish Evidence

- Preflight publish clone was clean at Task 3 commit `80042ae0c9c1413859f8da564f07991a7b809185` on `feat/live-rider-markers`.
- SHA-256 hashes matched for all ten source/publish files after commit.
- Commit: `73042fa7c1f8ea976664d8848a5d6cc5a9492a56`
- Subject: `feat(auth): add restrained account security prompt`
- Publish clone is clean; `git diff HEAD^ HEAD --check` passed.

## Preservation And Deferred Work

- No source reset, clean, restore, stash, or source commit was used. Other intentional source-worktree changes were preserved and not mirrored.
- No deploy or Supabase dashboard/provider configuration occurred. Provider setup remains Task 10 manual work.
- Task 5 account/deletion evidence is recorded in `docs/2026-09-25-task-05-account-deletion-review.md`; Task 6 disclosure evidence is recorded in `docs/2026-09-26-task-06-background-location-review.md`; Task 7 site evidence is recorded in `docs/2026-09-26-task-07-public-site-blocker.md`; Task 8 worksheet is `docs/play-console-1.0.0+21-compliance-worksheet.md`. Task 9 is next.
