# First private GitHub push preparation

## Repository preservation

The original `feat/live-rider-markers` worktree and its Git history are preserved.
Publish only from `.security-staging/publish`, the separate sanitized clone.
Do not push the original repository: it retains the pre-sanitization history.
The clean clone's origin is `https://github.com/aman0671/ridegether.git`.
Only `feat/live-rider-markers` is authorized for this push; no merge, force push,
deployment, workflow run, or production release is included.

Source commit `6327f51` exists and already contains the iOS preparation and
configuration contract test. History sanitization changes its commit ID.
`1a00772` is absent. No unknown changes from that commit were invented.

## Security evidence

- Gitleaks 8.30.0 ran with 100% redaction against all reachable original Git
  history, the entire original working directory, the sanitized history,
  the clean checkout, and staged changes.
- A supplemental object scan covered reachable blobs and commit/tag messages,
  including tool refs; filesystem checks included ignored files. A separate
  extended-path scan read 1,164 long-path files with no unreadable files or hits.
- Removed the documented Supabase publishable client key, corporate proxy
  reference, and old personal path from publishable history. Corporate author
  and committer email addresses are replaced with the GitHub noreply identity.
  Removed historical local audit/sanitizer helpers and excluded tool-only refs
  from the mirror.
- The sanitized history and staged source passed Gitleaks. Supplemental source
  matches were reviewed as placeholders, property lookups, or PEM delimiter
  parsing, not embedded private credentials.
- No actual service-role key, backend Google key, PAT, signing password,
  private key, keystore, or service-account JSON was identified in publishable
  history. No private credential requiring rotation was identified. The removed
  Supabase publishable key is a public client identifier, not a service-role key.
- Real Android configuration/signing files, local client configuration, iOS
  Secrets.xcconfig, `.env` files, keystores, Supabase `.temp`, build outputs,
  Gradle caches, and `.dart_tool` are excluded. Only sanitized credential
  examples are included. Existing Gradle wrapper scripts/JAR are source tooling
  and are now tracked for reproducible clones.
- Production-readiness handoffs were locally ignored; their sanitized Markdown
  files are included explicitly. The laptop-local `AGENT.md` instruction file
  and other agent scratch files remain local and are excluded from publication.

Raw audit reports and tool downloads are local temporary files, not repository
contents. No credential values are included in this report.

## Verification

- Flutter 3.47.5 / Dart 3.13.4: **282 tests passed**, including the iOS contract.
  This is one patch newer than the recorded Flutter 3.47.4 baseline.
- Flutter analysis: one existing informational unnecessary import in
  `test/rides/live_ui_test.dart`; no errors or warnings.
- Dart format check: 27 existing files would change. The check used
  `--output=none`; unrelated files were not reformatted.
- Deno 2.9.6: **119 tests passed**, with `--allow-env` and read access limited
  to `supabase/functions/ride-api-v2` and `supabase/deploy` for source contracts.
- Deno format check: all nine files passed after line-ending normalization in
  `integrity.ts` and `integrity_test.ts`.
- Android app unit tests and release lint: **passed** under Temurin
  21.0.12.1+1 and Gradle 9.3.1; 526 tasks completed. The first attempt was
  interrupted when Windows refused to create a Dart worker thread. A visible
  retry exposed and fixed one car-toast constant lint error, then completed
  successfully in 3m10s with one Gradle worker.
- Staged whitespace check passed after removing extra trailing blank lines
  from newly included handoff documents.
- Independent preservation review: all 431 eligible files matched after newline
  normalization; all four intentional legacy `ride-api` deletions were retained.

## Review follow-up

The HTTP handler indexes `IP_ACTION_LIMITS` with `body.action`, but the table
contains `ride_lookup` while actual requests use `preview` or `join`. Thus the
documented secondary IP ceiling is not applied to those actions. The separate
user-level shared lookup limiter remains active. Record and fix this in a focused
future backend change; this source-preservation task does not deploy or modify
the existing backend behavior.

## iOS CI proposal — not implemented

The owner explicitly chose to keep this as a proposal only:

1. A single manually triggered (`workflow_dispatch`) macOS job with repository
   contents read permission and a bounded timeout.
2. Pin Flutter to the repository's recorded revision, resolve dependencies,
   and preserve the vendored navigation plugin and Swift Package Manager setup.
3. Run the existing iOS configuration contract and focused navigation/alert tests.
4. Run `flutter build ios --simulator --debug --no-codesign`.
5. No real API keys, signing credentials, App Store upload, or deployment.

This would verify simulator compilation only. The principal native iOS gap
remains `RideAlertPlatform`: notifications, message sound, SOS audio, offline
acknowledgment, durable pending synchronization, and active-ride recovery.
Real iPhone and mixed-platform validation remain required. CarPlay is separate.
