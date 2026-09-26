# Linked-Account Self-Service Deletion Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let linked RideGether users delete their accounts from the app or public website while hiding deletion from guests and requiring leaders to end their ride separately.

**Architecture:** Keep `ride-api-v2` as the only server entry point and harden its existing `delete_account` action so it can never end a ride. The Flutter Account screen and a small browser state machine both call that action with `endLedRides: false`; the website authenticates linked users with Supabase Google OAuth or an email magic link and keeps its auth storage separate from the legacy web prototype.

**Tech Stack:** Flutter/Dart, Supabase Auth and Edge Functions, Deno/TypeScript, static HTML/CSS/ES modules, Node's built-in test runner, Netlify draft deploys.

**Spec:** `docs/superpowers/specs/2026-09-25-play-compliance-auth-deletion-design.md`

## Global Constraints

- Target the next Android build as `1.0.0+22`; do not reuse the already built `+21` artifact.
- `ride-api-v2` remains the only live Edge Function.
- Anonymous guests have no account-deletion controls; eligible temporary identities are removed by ride-end cleanup.
- A regular rider may delete a linked account; an active leader must end the ride through the normal ride flow first.
- `delete_account` accepts only the literal `endLedRides: false`; no app or website path sends `true`.
- Use the phrase **RideGether group messages** in public and Play-facing copy.
- Keep the legacy website root unchanged; add no web ride features and no `/ride/*` rewrite.
- Never commit Supabase keys, OAuth secrets, signing credentials, `.env` files, `runtime-config.js`, Netlify state, keystores, or service-account JSON.
- Use no production Netlify deploy, Play upload/submission, backend deployment, merge, force push, or rollout without its explicit approval gate.
- The proposed iOS GitHub Actions workflow and CarPlay remain out of scope.

## Review Focus

- **Old or modified client sends `endLedRides: true`:** the API rejects it without ending any ride; Task 1 pins this invariant.
- **Legacy web guest session exists on the same origin:** the deletion page uses a separate Supabase storage key and never exposes deletion to an anonymous user; Tasks 4 and 5 test this.
- **Unknown email requests a magic link:** Supabase receives `shouldCreateUser: false`, and the page reveals no account existence details; Task 4 tests the exact call and neutral copy.
- **Edge Function returns a non-2xx leader error:** the browser adapter reads the safe JSON error from `FunctionsHttpError.context`, shows end-the-ride guidance, and never retries with `true`; Task 5 tests this.
- **Deletion is pending or local sign-out fails:** pending stays retryable, while backend-confirmed deletion remains terminal with a separate local-session warning; Tasks 2, 4, and 5 test both paths.

---

### Task 1: Enforce separate ride ending in `ride-api-v2`

**Files:**
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/handler.ts:821-840`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts:1308-1370`

**Interfaces:**
- Consumes: existing `handleDeleteAccount(deps, auth, body)` and `RideApiDeps.deleteAccount(userId, endLedRides)`.
- Produces: `delete_account` accepts exactly `{ action: 'delete_account', endLedRides: false }`; every other `endLedRides` value returns `invalid_end_led_rides` before cleanup or ride ending.

- [ ] **Step 1: Replace the combined-operation contract test with a failing invariant test**

Rename the test to `account deletion rejects endLedRides true without ending a ride`. Assert that a leader request with `endLedRides: true` returns `{ error: 'invalid_end_led_rides' }`, leaves `atomicEndCalls` at zero, leaves `cleanedRideIds` empty, and makes no account-cleanup call. Keep the existing `false` leader test expecting `leader_must_end_before_account_delete`.

- [ ] **Step 2: Run the focused Edge Function tests and verify the new test fails**

Run from `ridegether_v2`:

```powershell
deno test --allow-env --allow-read --filter "account deletion" supabase/functions/ride-api-v2/ride_api_contract_test.ts
```

Expected: FAIL because the current handler accepts `true` and ends the led ride.

- [ ] **Step 3: Restrict `handleDeleteAccount` to literal `false`**

Change validation to reject any value other than `false`, then call `deps.deleteAccount(auth.userId, false)`. Do not change the database helper signature or add another Edge Function.

- [ ] **Step 4: Run focused and full Edge Function verification**

```powershell
deno fmt --check supabase/functions/ride-api-v2
deno lint supabase/functions/ride-api-v2
deno test --allow-env --allow-read --filter "account deletion" supabase/functions/ride-api-v2/ride_api_contract_test.ts
deno test --allow-env --allow-read supabase/functions/ride-api-v2
```

Expected: formatting and lint pass; all account-deletion tests and the full Edge suite pass.

- [ ] **Step 5: Commit the backend invariant**

```powershell
git add ridegether_v2/supabase/functions/ride-api-v2/handler.ts ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts
git commit -m "fix(account): require leaders to end rides separately"
```

---

### Task 2: Align the Flutter Account screen with linked-account deletion

**Files:**
- Modify: `ridegether_v2/lib/features/account/presentation/account_screen.dart:88-245`
- Modify: `ridegether_v2/lib/features/rides/data/ride_api.dart:310-324`
- Modify: `ridegether_v2/test/account/account_screen_test.dart`
- Modify: `ridegether_v2/test/rides/ride_api_test.dart`

**Interfaces:**
- Consumes: Task 1's false-only backend contract and `AccountState.isAnonymous`.
- Produces: `RideApi.deleteAccount()` with no boolean parameter; it always sends `endLedRides: false`. `AccountScreen` shows deletion help and controls only when `isAnonymous == false`.

- [ ] **Step 1: Write failing Flutter tests for guest, rider, and leader states**

Extend the account-screen harness with an explicit `AccountState initialAccountState`. Assert:

- an anonymous guest sees linking and Privacy Policy but neither **Account deletion help** nor **Delete account**;
- a linked user sees both deletion entries;
- a linked active leader tapping **Delete account** sees **End the ride before deleting your account**, has no destructive confirmation, and makes no `delete_account` call;
- a linked active non-leader confirms deletion and sends `endLedRides: false`;
- pending retry sends `false` again and signs out only after `complete`.

Update the RideApi unit test to call `deleteAccount()` and expect the fixed request body.

- [ ] **Step 2: Run the focused Flutter tests and verify they fail for the intended reasons**

```powershell
flutter test test/account/account_screen_test.dart test/rides/ride_api_test.dart
```

Expected: FAIL because guest deletion is visible, leaders receive the combined operation, and `deleteAccount` still accepts a boolean.

- [ ] **Step 3: Make `RideApi.deleteAccount()` always send `false`**

Remove the `endLedRides` parameter and keep the return type `Future<AccountDeletionResult>`. Update every caller and retry path to use the parameterless method.

- [ ] **Step 4: Update AccountScreen visibility and leader guidance**

Render deletion help, the delete button, progress, retry, and deletion errors only for linked accounts. In `_confirmDeletion`, detect an active leader before showing the destructive dialog; show a non-destructive informational dialog directing the leader to end the ride through the normal ride screen, then return without calling the API. Remove `_pendingEndLedRides` and all combined end-and-delete copy.

- [ ] **Step 5: Run focused checks and format only touched Dart files**

```powershell
dart format lib/features/account/presentation/account_screen.dart lib/features/rides/data/ride_api.dart test/account/account_screen_test.dart test/rides/ride_api_test.dart
git diff --check
flutter test test/account/account_screen_test.dart test/rides/ride_api_test.dart test/rides/live_ui_test.dart
flutter analyze
```

Expected: all focused tests pass and analyze reports no issues.

- [ ] **Step 6: Commit the Flutter behavior**

```powershell
git add ridegether_v2/lib/features/account/presentation/account_screen.dart ridegether_v2/lib/features/rides/data/ride_api.dart ridegether_v2/test/account/account_screen_test.dart ridegether_v2/test/rides/ride_api_test.dart
git commit -m "fix(account): separate leader ride ending from deletion"
```

---

### Task 3: Replace support-request copy with the self-service page shell

**Files:**
- Modify: `ridegether_site/privacy/index.html`
- Modify: `ridegether_site/delete-account/index.html`
- Delete: `ridegether_site/delete-requested/index.html`
- Modify: `ridegether_site/_redirects`
- Modify: `ridegether_site/styles.css`
- Modify: `ridegether_site/test/site_contract.test.mjs`

**Interfaces:**
- Consumes: runtime fields `supabaseUrl`, `supabaseKey`, and `apiFunction` from `runtime-config.js`.
- Produces: DOM IDs used by Task 5: `deletion-status`, `google-sign-in`, `email-form`, `email`, `send-magic-link`, `delete-confirmation`, `confirm-delete`, `retry-delete`, and `sign-out`.

- [ ] **Step 1: Rewrite static contract tests to describe the new public behavior**

Assert that the privacy policy uses **RideGether group messages** in collection, sharing, and ride-end deletion copy. Assert that `/delete-account` loads `/runtime-config.js` and `/delete-account/app.js`, contains Google and email entry points plus a hidden explicit deletion confirmation, and contains no `data-netlify`, form-name, honeypot, manual-support, or request-received language. Remove the `/delete-requested` contract and keep the analytics prohibition.

- [ ] **Step 2: Run the site contract and verify it fails**

```powershell
node --test ridegether_site/test/site_contract.test.mjs
```

Expected: FAIL against the old Netlify request form and ambiguous message copy.

- [ ] **Step 3: Update privacy and deletion HTML**

Use **RideGether group messages** consistently. Change Netlify's service-provider description to website hosting only. Replace the manual form with signed-out authentication controls, neutral email-sent status, signed-in consequence summary, explicit confirmation, leader guidance, pending retry, success, and local sign-out containers. Do not show account-specific data before authentication.

- [ ] **Step 4: Remove the obsolete request receipt page and route**

Delete `delete-requested/index.html` and its `_redirects` entry. Keep `/privacy` and `/delete-account` explicit 200 rewrites and keep `/ride/*` absent.

- [ ] **Step 5: Add only the CSS states required by the deletion page**

Reuse existing `.btn`, `.notice`, `.error`, `.success`, `.hidden`, and policy styles. Add focused rules for the authentication and confirmation groups; do not restyle the legacy root.

- [ ] **Step 6: Run the static contract and commit**

```powershell
node --test ridegether_site/test/site_contract.test.mjs
git add ridegether_site/privacy/index.html ridegether_site/delete-account/index.html ridegether_site/delete-requested/index.html ridegether_site/_redirects ridegether_site/styles.css ridegether_site/test/site_contract.test.mjs
git commit -m "feat(web): replace deletion request with self-service shell"
```

Expected: all site contract tests pass.

---

### Task 4: Implement and test the browser deletion state machine

**Files:**
- Create: `ridegether_site/delete-account/deletion_controller.mjs`
- Create: `ridegether_site/test/deletion_controller.test.mjs`

**Interfaces:**
- Consumes: an injected `auth` object with `getSession`, `signInWithOAuth`, `signInWithOtp`, and `signOut`; injected `invokeDeleteAccount(): Promise<{ deletion?: string, error?: string }>`; injected `onStateChange(state)`.
- Produces: `isLinkedAccountUser(user)` and `createDeletionController({ auth, invokeDeleteAccount, redirectUrl, onStateChange })`, returning `initialize()`, `signInWithGoogle()`, `sendMagicLink(email)`, `confirmDeletion()`, `retryDeletion()`, and `signOut()`. State phase is one of `loading`, `signedOut`, `guest`, `ineligible`, `emailSent`, `ready`, `deleting`, `pending`, `leaderBlocked`, `complete`, or `error`; state may carry `errorCode` or `warningCode` but never tokens or raw backend errors.

- [ ] **Step 1: Write failing pure Node tests for every state transition**

Test these exact behaviors:

- no session becomes `signedOut`;
- `user.is_anonymous == true` becomes `guest` and cannot call deletion;
- a non-anonymous user without a Google or email identity becomes `ineligible` and cannot call deletion;
- Google uses `signInWithOAuth({ provider: 'google', options: { redirectTo } })`;
- email uses trimmed input and `signInWithOtp({ email, options: { emailRedirectTo: redirectUrl, shouldCreateUser: false } })`;
- invalid email is rejected locally without an auth call, while an unknown-address response uses the same neutral `emailSent` copy as an existing address;
- `complete` signs out with `{ scope: 'local' }` and becomes `complete`;
- a local sign-out failure after `complete` remains `complete` with `warningCode: 'local_sign_out_failed'` and never reports that the local session was cleared;
- `pending` remains authenticated and `retryDeletion()` invokes the same false-only adapter again;
- `leader_must_end_before_account_delete` becomes `leaderBlocked` and never retries with a different request;
- auth/deletion failures expose neutral copy and do not claim success.

- [ ] **Step 2: Run the controller tests and verify the missing-module failure**

```powershell
node --test ridegether_site/test/deletion_controller.test.mjs
```

Expected: FAIL because `deletion_controller.mjs` does not exist.

- [ ] **Step 3: Implement the dependency-injected controller**

Keep DOM access and Supabase imports out of this module. Emit immutable state snapshots through `onStateChange`. A deletable user must be non-anonymous and have at least one `user.identities` provider equal to `google` or `email`. Treat both `complete` and an explicitly normalized `already_deleted` terminal response as complete; keep `pending` retryable; map the leader code separately; use the same neutral email-sent state when Supabase declines to reveal whether an address exists.

- [ ] **Step 4: Run the controller and static site suites**

```powershell
node --test ridegether_site/test/deletion_controller.test.mjs ridegether_site/test/site_contract.test.mjs
```

Expected: all tests pass.

- [ ] **Step 5: Commit the state machine**

```powershell
git add ridegether_site/delete-account/deletion_controller.mjs ridegether_site/test/deletion_controller.test.mjs
git commit -m "feat(web): add authenticated deletion state machine"
```

---

### Task 5: Wire Supabase browser auth and `ride-api-v2`

**Files:**
- Create: `ridegether_site/delete-account/delete_api.mjs`
- Create: `ridegether_site/delete-account/app.js`
- Create: `ridegether_site/test/delete_api.test.mjs`
- Modify: `ridegether_site/test/site_contract.test.mjs`

**Interfaces:**
- Consumes: Task 4 controller; Supabase browser client; `CONFIG.apiFunction || 'ride-api-v2'`.
- Produces: `createDeleteAccountInvoker({ functions, functionName })`, which always invokes `{ action: 'delete_account', endLedRides: false }` and returns a normalized `{ deletion }` or `{ error }` from success data or non-2xx error context.

- [ ] **Step 1: Write failing adapter tests**

Assert the exact false-only request body, `complete`, `pending`, leader error from normal data, leader error from an `error.context.json()` payload, malformed context fallback to `server_error`, and absence of a second invocation.

- [ ] **Step 2: Run the adapter test and verify it fails**

```powershell
node --test ridegether_site/test/delete_api.test.mjs
```

Expected: FAIL because the adapter module does not exist.

- [ ] **Step 3: Implement the normalized Edge Function adapter**

Do not construct a service-role client or direct database call. Normalize only the safe response fields `deletion` and `error`; discard arbitrary backend payload fields before returning to the controller.

- [ ] **Step 4: Wire the browser entry module**

Import `createClient` from the same Supabase JS v2 CDN used by the legacy root. Create the deletion client only when runtime configuration is complete, with `persistSession: true`, `autoRefreshToken: true`, `detectSessionInUrl: true`, and storage key `ridegether-delete-account-auth`. Wire DOM events to Task 4, render phase-specific controls and copy, and never call `signInAnonymously`.

- [ ] **Step 5: Add source contracts for the security boundaries**

Assert that the browser source contains the dedicated storage key, `shouldCreateUser: false`, `endLedRides: false`, and local sign-out; assert it contains no `signInAnonymously`, `service_role`, or `endLedRides: true`.

- [ ] **Step 6: Run all website tests and commit**

```powershell
node --test ridegether_site/test/site_contract.test.mjs ridegether_site/test/deletion_controller.test.mjs ridegether_site/test/delete_api.test.mjs
git add ridegether_site/delete-account/app.js ridegether_site/delete-account/delete_api.mjs ridegether_site/test/delete_api.test.mjs ridegether_site/test/site_contract.test.mjs
git commit -m "feat(web): enable linked-account self-service deletion"
```

Expected: all controller, adapter, and static contract tests pass.

---

### Task 6: Configure and validate a protected authentication preview

**Files:**
- Modify only if implementation evidence requires it: `ridegether_site/netlify.toml`
- Never create or commit: `ridegether_site/runtime-config.js`, `.env*`, `.netlify/state.json`, OAuth client secrets, or test-account credentials.

**Interfaces:**
- Consumes: Tasks 3-5 website and existing ignored/runtime Netlify variables.
- Produces: stable protected draft alias `https://account-delete-preview--ridegether.netlify.app/delete-account` and approved Supabase redirect entries for that URL and `https://ridegether.netlify.app/delete-account`.

- [ ] **Step 1: Verify Supabase Auth settings without exposing values**

Confirm Google provider availability, email OTP availability, and the redirect allow list. Add only the exact preview and production deletion URLs. Keep the Google provider secret in Supabase; do not put it in Netlify or Git.

- [ ] **Step 2: Run a local build with process-only runtime values**

Use the existing ignored Supabase configuration and captured public browser Maps configuration only in the visible PowerShell process. Run `netlify build --context deploy-preview`, verify generated `runtime-config.js` has nonempty required fields without printing them, and delete it after deployment.

- [ ] **Step 3: Deploy a stable draft alias without `--prod`**

```powershell
netlify deploy --alias account-delete-preview --no-build --dir . --json --message "Linked-account deletion preview"
```

Expected: a draft deploy URL under `account-delete-preview--ridegether.netlify.app`; production URL and deploy ID remain unchanged.

- [ ] **Step 4: Perform authenticated manual validation with disposable linked test accounts**

Validate Google return, email magic-link return, neutral unknown-email response, regular-rider deletion, pending retry, local sign-out, and leader rejection until the separate app ride-end action completes. Confirm anonymous/guest sessions have no delete control. Never use a real personal account for destructive testing.

- [ ] **Step 5: Record only non-sensitive evidence**

Record draft deploy ID, route/status results, provider path pass/fail, and deletion outcomes. Do not record emails, tokens, API keys, cookies, or raw auth/error responses. Stop for review; do not deploy production.

---

### Task 7: Update Play evidence, verify `+22`, and stop before publication

**Files:**
- Create: `docs/play-console-1.0.0+22-compliance-worksheet.md`
- Modify: `ridegether_v2/pubspec.yaml`
- Verify unchanged: `ridegether_v2/pubspec.lock`
- Output outside Git: signed AAB, `mapping.txt`, and split Dart debug symbols.

**Interfaces:**
- Consumes: Tasks 1-6 and the existing `+21` compliance worksheet structure.
- Produces: reviewed `+22` worksheet, commit set, security evidence, and a signed local `+22` artifact; no upload or production deploy.

- [ ] **Step 1: Write and verify the `+22` compliance worksheet**

Copy only reusable structure from the `+21` worksheet. Update account deletion to Google/email self-service, guests to ride-end cleanup, leader deletion to end-first behavior, and collected message wording to **RideGether group messages**. Keep Background Location Declaration/video and Data safety as incomplete until verified against the final build.

- [ ] **Step 2: Run focused and full source verification**

From `ridegether_v2`:

```powershell
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
deno fmt --check supabase/functions/ride-api-v2
deno lint supabase/functions/ride-api-v2
deno test --allow-env --allow-read supabase/functions/ride-api-v2
node --test ../ridegether_site/test/site_contract.test.mjs ../ridegether_site/test/deletion_controller.test.mjs ../ridegether_site/test/delete_api.test.mjs
.\android\gradlew.bat -p android :app:testDebugUnitTest :app:lintRelease
```

Expected: every command passes. If third-party Gradle tests fail independently, classify them separately; the app-owned tasks must still pass.

- [ ] **Step 3: Run the full redacted security gate before another push**

Scan the nonignored working tree, staged projection, and reachable Git history with Gitleaks redaction. Confirm ignored real secrets, keystores, iOS `Secrets.xcconfig`, `.env*`, Supabase `.temp`, generated output, Netlify state/runtime config, and service-account JSON are absent from staged/tracked files. Never print raw findings.

- [ ] **Step 4: Bump only the build version to `1.0.0+22`**

Update `pubspec.yaml`, run `flutter pub get`, and verify `pubspec.lock` has no dependency drift. Commit the worksheet and version only after source/security checks pass.

- [ ] **Step 5: Build and verify the signed obfuscated AAB outside Git**

Use the existing ignored signing configuration. Retain the AAB, R8 mapping, Dart split-debug-info, SHA-256, and signing verification under the established external release-artifact directory. Do not stage artifacts or signing material.

- [ ] **Step 6: Re-run final checks affected by the version commit**

Verify clean publish clone, expected commit IDs, upstream relationship, version, artifact hash, and a final redacted reachable-history scan. Push the feature branch without force only after the normal push security gate passes.

- [ ] **Step 7: Stop at the production and Play approval gates**

Present the protected preview and local `+22` artifact for review. Require separate explicit approval before `netlify deploy --prod`, replacing a Play draft, uploading/submitting an AAB, or changing any rollout state.
