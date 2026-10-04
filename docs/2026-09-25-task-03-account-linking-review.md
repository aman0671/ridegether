# Task 3 Review Record: Account Identity Linking

Date: 2026-09-25
Status: Tasks 3-8 complete. Task 9 has not started.

## Preceding Tasks

These earlier slices were already complete before Task 3 began:

- Task 1, database cleanup: publish commit `c8b1b209db243d3026a149a25c0904103bc9ebd2`; Node contract tests passed 5/5 and clean-stack pgTAP passed 57/57.
- Task 2, Edge identity-cleanup consumer: publish commit `66fc697529d139079011e3ebc623d9c0bbb97043`; RLS pgTAP passed 19/19, deletion pgTAP 43/43, migration/deploy contract tests 5/5, `ride-api-v2` Deno tests 129/129, and `deno check` exited 0. Its staged Gitleaks scan found no leaks.

The detailed rationale and earlier environment decisions remain in `.superpowers/sdd/2026-09-25-play-compliance-auth-deletion/progress.md` in this worktree. Task 3's evidence is recorded below because that progress ledger is ignored by Git.

## Scope

Implemented Task 3 from `.superpowers/sdd/2026-09-25-play-compliance-auth-deletion/claude/task-03-account-linking.md` and its master-plan section. The goal was to let an anonymous Supabase rider link Google or email without changing the rider UUID, and to prevent an existing-account fallback from changing identity during an active ride. No sign-in prompt UI or account deletion UI was started.

## Implementation

- `ridegether_v2/lib/features/account/domain/account_state.dart` defines account UUID, anonymous, busy, and stable error state.
- `ridegether_v2/lib/features/account/data/account_repository.dart` defines `AccountRepository.current` and `.changes`, maps Supabase auth-state changes into account state, links Google through `linkIdentity`, upgrades email through `updateUser`, sends an existing-account OTP link, and performs local-only sign-out. Supabase exceptions map to stable non-secret codes.
- `ridegether_v2/lib/features/account/application/account_controller.dart` subscribes to auth-state updates, validates email before repository access, maintains busy/error state, and keeps the current identity on link errors. An existing-email conflict produces `identity_in_use_active_ride` during an active ride without signing out or sending an OTP. With no active ride, the controller signs out locally and sends one OTP link; this fallback is intentionally owned by the controller, not repeated by the repository. It also exposes the planned existing-email sign-in and post-deletion sign-out entry points for later consumers.
- `ridegether_v2/lib/features/auth/auth_bootstrap.dart` reads the actual Supabase user's `isAnonymous` value for a persisted session and synchronizes the account controller.
- `ridegether_v2/lib/main.dart` creates one Supabase-backed account controller and gives it the `AppRouter.sessionController` active-ride check; the same controller is passed into auth bootstrap.
- `ridegether_v2/android/app/src/main/AndroidManifest.xml` adds one browsable callback filter for scheme `app.ridegether.mobile`, host `login-callback`, with `android:autoVerify="false"`.
- `ridegether_v2/test/account/account_controller_test.dart` covers initial anonymous state, Google/email UUID preservation, blank and invalid email, retained guest identity on failure, active-ride conflict safety, exactly-once no-active-ride fallback, and repository auth-state changes.
- `ridegether_v2/test/auth/auth_bootstrap_test.dart` also covers preserving anonymous status for a persisted guest session.

## Verification Evidence

- RED: `flutter test test/account/account_controller_test.dart` failed before implementation because account classes were absent. After the tests were aligned with the master-plan repository stream contract, the same focused test also failed against the old incompatible interface.
- GREEN: `flutter test test/account/account_controller_test.dart test/auth/auth_bootstrap_test.dart` passed, 13 tests total.
- Static analysis: `flutter analyze lib/main.dart lib/features/account lib/features/auth/auth_bootstrap.dart` completed with `No issues found!`.
- Formatting: `dart format lib/main.dart lib/features/account lib/features/auth/auth_bootstrap.dart test/account/account_controller_test.dart test/auth/auth_bootstrap_test.dart` completed.
- Manifest check: exactly one `app.ridegether.mobile://login-callback` scheme/host match; `android:autoVerify="false"` is present.
- Staging check: staged file names were compared to the seven-file Task 3 allowlist; `git diff --cached --check` passed.
- Secret scan: Gitleaks 8.30.1 scanned the staged diff via stdin with `--redact`; 22,942 bytes were scanned and no leaks were found.

## Publish Commit

- Before mirroring, `.security-staging/publish` was clean at `66fc697529d139079011e3ebc623d9c0bbb97043` on `feat/live-rider-markers`.
- Only the seven Task 3 files listed above were mirrored. Source and publish SHA-256 hashes matched for all seven, including a post-commit check.
- Commit: `80042ae0c9c1413859f8da564f07991a7b809185`
- Subject: `feat(auth): link guest accounts with Google or email`
- The publish clone was clean after the commit, and `git diff HEAD^ HEAD --check` passed.

## Preservation And Review Limits

- Work was performed in the preserved `feat/live-rider-markers` source worktree. No reset, clean, restore, stash, or source-worktree commit was used. The source worktree has other intentional uncommitted changes that were not discarded or mirrored.
- At the time of this record, each of the seven current source files is byte-for-byte equal to its counterpart in publish commit `80042ae0c9c1413859f8da564f07991a7b809185`. They can appear modified/untracked in the source worktree because that worktree and the publish clone have different Git histories.
- Tests use a fake `AccountRepository`; no live Supabase provider, OAuth redirect, or email-confirmation flow was exercised. Full-app tests were not run for this task.
- Supabase dashboard configuration (manual identity linking, Google credentials, email magic links, and the allowed redirect URI) remains a Task 10 manual gate.
- Task 4 prompt evidence is recorded in `docs/2026-09-25-task-04-sign-in-prompt-review.md`; Task 5 account/deletion evidence is recorded in `docs/2026-09-25-task-05-account-deletion-review.md`; Task 6 disclosure evidence is recorded in `docs/2026-09-26-task-06-background-location-review.md`; Task 7 site evidence is recorded in `docs/2026-09-26-task-07-public-site-blocker.md`; Task 8 worksheet is `docs/play-console-1.0.0+21-compliance-worksheet.md`. Task 9 is next.
