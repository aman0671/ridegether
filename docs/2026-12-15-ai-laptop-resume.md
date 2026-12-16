# RideGether AI Laptop Resume Handoff

Updated: 2026-12-17

## macOS handoff

- Start from the pushed `feat/live-rider-markers` branch. Work in `ridegether_v2/` and keep iOS changes on a separate branch so the Android release work can continue in parallel. Preserve any changes already made on the Mac.
- Continue `RG-018` for the iPhone app. The bundle ID is `app.ridegether.mobile` and the Xcode deployment target is iOS 16.0. Check the simulator first and review the shared runtime's `AndroidRideAlertPlatform` initialization when validating the iOS alert and recovery paths. CarPlay is tracked separately under `RG-036`; the simulator CI workflow remains a proposal.
- Use a staging Supabase configuration for functional tests. Hosted staging passed Places search, motorcycle route preview, ride creation, and private Realtime message delivery. Production still needs the coordinated backend cutover. Keep the iOS Google key in the ignored `ios/Flutter/Secrets.xcconfig` and use an ignored local Dart defines file for staging configuration.

## Windows resume notes from December 15

- Repository: RideGether, Flutter app in `ridegether_v2/`.
- Branch: `feat/live-rider-markers`.
- Remote: `origin` (`https://github.com/aman0671/ridegether.git`).
- The remote branch was equal to local commit `08160ad` before this handoff and the current uncommitted work was prepared for a normal forward push. After checkout, run `git status -sb` and `git log -1 --oneline` to confirm the pushed resume point.
- Do not reset, clean, or discard local changes. Keep working on this branch.

## Completed In This Worktree

- Implemented signed active-route candidate proofs bound to the ride, leader, route version, endpoints, travel mode, waypoints, route legs, and stop progress, with expiry and tamper rejection.
- Added the forward migration `ridegether_v2/supabase/migrations/20261215000000_guard_route_replacement_stop_progress.sql`. It serializes route replacement with stop progress, rejects stale progress, blocks new route changes while riders are waiting, and permits exact authorized replay. It is applied to the local database only; production was not changed.
- Updated Flutter and Android Auto route-change clients to carry stop-progress snapshots, preserve retry identity, and surface actionable waiting/stale/proof errors.
- Fixed intermediate-stop routing to use the canonical stored stop coordinates.
- Improved live map marker overlay lifecycle/rebinding, landscape ride-chat scrolling, malformed ride-message parsing, and Android Auto message-history refresh. Added focused regression coverage.
- Multi-stop editing supports up to eight stops. Along-route search is wired through the phone and Android Auto clients and local Edge Function.
- No production Edge Function deployment, production migration, store upload, or Git commit existed at the start of this handoff task. The local Edge runtime did not have a persistent `ACTIVE_ROUTE_CANDIDATE_PROOF_SECRET` configured.

## Verified Evidence

- Automated checks after the stop-safety changes: Flutter suite 582 passed; Edge API suite 192 passed; local pgTAP 387 assertions across 12 files passed; disposable database concurrency checks 48 across eight races passed; Flutter analysis reported no issues.
- The VS Code aggregate “RideGether: Run local gates” task shows exit code 1 from an earlier intermittent Flutter test-runner failure. Do not treat it as a fresh aggregate pass; rerun the gates on this checkout and record any failure precisely.
- Two connected Android phones previously completed QR join, bidirectional messages/SOS, shared rider markers, and navigation checks. Samsung marker display recovered after app restart; a lifecycle fix is now in the worktree. Latest changes were not installed on either phone.
- On 2026-12-15, Samsung's active-route editor returned four along-route fuel places. Selecting one and saving it into the editor showed one stop, but requesting its route preview ended with a generic error. The stop was not applied; the original active ride remained unchanged with two riders.
- A separate disposable local two-rider integration test used real Google route/search providers and a temporary in-memory proof secret. It passed: along-route search, signed two-stop preview and replacement, route delivery to the second rider, arrival, blocking changes while waiting, and leader resume to the next stop. Disposable users and ride were cleaned up. This proves the isolated backend flow, not the physical client flow or persistent secret setup.
- A common-credential-pattern scan of the outgoing diff returned no matches, and `git diff --check` was clean before the handoff document was added. Never put API keys, tokens, private keys, ride codes, or coordinates in this document or Git.

## Immediate Next Steps

1. Confirm the branch is clean and pushed on the receiving laptop; preserve the commit history and do not rewrite it.
2. Read `docs/quality/SECURITY_AUTHORIZATION_REVIEW.md` and the current execution plan before any backend rollout. Confirm the production rollout sequence and client compatibility requirements; production remains untouched.
3. Rerun the repository's local gates using `ridegether_v2/scripts/run-local-gates.ps1`. The configured Flutter launcher on the source laptop was `%LOCALAPPDATA%\RideGetherDevTools\flutter-3.47.9\flutter\bin\flutter.bat`; on another laptop, use the SDK recorded in `ridegether_v2/.dart_tool/package_config.json` or the project setup docs.
4. Diagnose the Samsung route-preview error with sanitized client/Edge logs. Configure the proof secret only in the local Edge runtime's secret store/environment, never in source, shell history, documentation, or committed env files. Restarting/serving the local Edge runtime can interrupt other local requests; record the original runtime setup and restore it afterward.
5. Build and install the latest debug client on both phones, then repeat multi-stop search, preview, confirm, proposal approval, stop arrival/wait/resume/skip, and stale-preview rejection. Use a disposable ride for any operation that changes authoritative group state.
6. Continue Android Auto DHU validation, physical car-QR scanning, and Android App Link/domain verification. The phone QR join already tested is not evidence for the car QR or verified App Links.
7. Continue the remaining release checklist, including trusted Play-delivered vehicle testing and offline/lock-screen/process-death/audio/multiple-SOS coverage. Do not claim release readiness from the current local evidence.

## Explicit Scope And Safety

- iOS and anti-abuse work were explicitly excluded from this work window; leave them pending.
- Do not deploy to production, apply production migrations, alter cloud billing/API configuration, upload a store build, or publish a release without separate explicit approval.
- Search results and a locally edited stop are not proof that a route was committed. Verify authoritative ride state after any test.
- Keep ride identifiers, join codes, user identifiers, coordinates, credentials, and device logs containing those values out of chat and documentation.
