# Play Compliance, Account Linking, and Data Deletion Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship Android `1.0.0+21` with restrained account linking, complete ride/account deletion, Play-compliant background-location disclosure, and reviewable public privacy/deletion pages.

**Architecture:** Keep anonymous Supabase Auth as the guest identity and upgrade it through Google OAuth or verified email. Keep `ride-api-v2` as the sole server boundary; transactional Postgres helpers delete ride/account records and an idempotent Edge Function cleanup worker removes Storage objects and Auth users. Flutter owns the user-facing account, disclosure, and prompt flows, while a static Netlify site supplies the public policy and deletion-request pages.

**Tech Stack:** Flutter/Dart, `supabase_flutter`, GoRouter, `permission_handler`, Deno/TypeScript, Supabase Postgres/Auth/Storage, pgTAP, static HTML/CSS/JavaScript, Netlify Forms, Google Play Console.

**Spec:** `docs/superpowers/specs/2026-09-25-play-compliance-auth-deletion-design.md`

## Global Constraints

- Keep `ride-api-v2` as the only live Edge Function.
- Keep Android Auto templates unchanged until a Play-installed build is tested on the real vehicle display.
- Guest use remains available; sign-in encouragement is dismissible and suppressed for at least 14 days.
- Leave Ride and End Ride never offer or request account deletion.
- Ending a ride deletes all ride-scoped data; linked accounts remain and eligible anonymous accounts are removed.
- The public developer identity is **Ayushman Priyadarshi** and the support/privacy contact is **ayushmanintel@gmail.com**.
- Use `https://ridegether.netlify.app/privacy` and `https://ridegether.netlify.app/delete-account` as the final public URLs.
- Never commit service-role keys, OAuth client secrets, Google API keys, passwords, signing files, `.env` files, or real iOS secrets.
- Keep the existing `+20` Play release as an unpublished draft until the compliant `+21` artifact is approved.
- Do not deploy, roll out, publish, merge, or alter Play releases without the corresponding explicit approval.
- Run long test/build commands in the visible PowerShell terminal and wait for the user to report completion instead of polling.
- Run Flutter, Supabase, and Deno commands from `ridegether_v2`; run Git, documentation, and `ridegether_site` commands from the repository root unless the step changes directory explicitly.
- Keep the proposed macOS iOS simulator workflow unimplemented.

## Review Focus

- A guest who leaves and rejoins from the same installation must reactivate exactly one membership and retain the active ride's messages and alerts; Task 1 pins this in pgTAP and Task 2 pins the Edge Function response.
- An anonymous user queued after one ride ends must not be deleted while another active ride references the same user; Tasks 1 and 2 test the database recheck and cleanup worker.
- A linked account must never be deleted by automatic end-of-ride cleanup, even if the queued record was created while the ride was active; Task 2 tests the final Auth metadata check.
- Background permission must never be requested before the prominent disclosure or after **Not now**; Task 6 tests call order and cancellation.
- An identity-link conflict must not switch users during an active ride or destroy the guest session; Task 3 tests both conflict states.

---

### Task 1: Transactional ride and account cleanup schema

**Files:**
- Create: `ridegether_v2/supabase/migrations/20260925000000_play_compliance_deletion.sql`
- Create: `ridegether_v2/supabase/tests/play_compliance_deletion.sql`
- Modify: `ridegether_v2/supabase/deploy/android_live_upgrade.sql`

**Interfaces:**
- Consumes: existing `rides`, `ride_members`, `ride_access`, `last_locations`, `ride_routes`, `ride_events`, `ride_event_acknowledgements`, `private.sos_route_summary_cache`, `private.rate_limit_counters`, and `user_entitlements` tables.
- Produces: `private.pending_identity_cleanup`, `public.ride_api_v2_end_ride(uuid, uuid) -> jsonb`, `public.ride_api_v2_prepare_account_deletion(uuid, boolean) -> jsonb`, `public.ride_api_v2_has_active_membership(uuid) -> boolean`, and `public.ride_api_v2_finish_identity_cleanup(uuid) -> void`.

- [ ] **Step 1: Write the failing pgTAP tests**

Create `play_compliance_deletion.sql` with fixtures for a leader, a guest rider, a linked rider, and a guest referenced by a second active ride. Assert these concrete outcomes:

```sql
select is(
  (select count(*) from public.ride_members
   where ride_id = '00000000-0000-0000-0000-000000000101'
     and user_id = '00000000-0000-0000-0000-000000000002'),
  1::bigint,
  'leave preserves one membership row'
);

select is(
  (select left_at is null from public.ride_members
   where ride_id = '00000000-0000-0000-0000-000000000101'
     and user_id = '00000000-0000-0000-0000-000000000002'),
  true,
  'rejoin reactivates the existing membership'
);

select is(
  (select count(*) from public.rides
   where id = '00000000-0000-0000-0000-000000000101'),
  0::bigint,
  'end removes the ride row and cascades ride-scoped data'
);

select is(
  (select count(*) from private.pending_identity_cleanup
   where user_id in (
     '00000000-0000-0000-0000-000000000001',
     '00000000-0000-0000-0000-000000000002',
     '00000000-0000-0000-0000-000000000003'
   )),
  3::bigint,
  'end queues every former member for identity classification'
);

select is(
  public.ride_api_v2_has_active_membership(
    '00000000-0000-0000-0000-000000000004'
  ),
  true,
  'cleanup cannot delete a guest still referenced by another active ride'
);
```

Also assert that events, acknowledgements, routes, locations, access rows, members, SOS cache rows, and ride-scoped rate-limit rows are gone; a non-leader cannot end the ride; a leader must explicitly pass `true` to combine account deletion with ending their active ride; and repeated cleanup preparation is idempotent.

- [ ] **Step 2: Run the database test and verify it fails**

Run from `ridegether_v2`:

```powershell
supabase db reset
supabase test db supabase/tests/play_compliance_deletion.sql
```

Expected: FAIL because the cleanup table and new JSON-returning RPC contracts do not exist and end ride still retains the ride.

- [ ] **Step 3: Implement the cleanup queue and transactional RPCs**

Create a private, fail-closed queue:

```sql
create table private.pending_identity_cleanup (
  user_id uuid primary key,
  avatar_path text,
  delete_linked_account boolean not null default false,
  source_ride_id uuid,
  requested_at timestamptz not null default now(),
  attempts integer not null default 0,
  last_error text
);

alter table private.pending_identity_cleanup enable row level security;
revoke all on private.pending_identity_cleanup from public, anon, authenticated;
grant select, insert, update, delete on private.pending_identity_cleanup to service_role;
```

Replace `ride_api_v2_end_ride` in a transaction that locks and verifies the ride, captures the complete ride JSON and distinct member cleanup candidates, removes ride-scoped cache/rate-limit rows, inserts cleanup candidates, deletes the `rides` row so foreign-key cascades remove all dependent ride data, and returns:

```json
{
  "ride": { "id": "captured-before-delete", "status": "ended" },
  "cleanupUserIds": ["former-member-user-id"]
}
```

`ride_api_v2_prepare_account_deletion` must reject an active leader unless `p_end_led_rides` is true. With confirmation, it deletes every ride led by that user through the same cleanup path. For a non-leader, it deletes their memberships so member-owned locations, events, and acknowledgements cascade, queues the authenticated user with `delete_linked_account = true`, and removes personal entitlement data.

Grant these functions only to `service_role`; revoke `public`, `anon`, and `authenticated`. Mirror the final migration verbatim in the deploy SQL bundle.

- [ ] **Step 4: Run the new and existing database tests**

```powershell
supabase db reset
supabase test db supabase/tests/play_compliance_deletion.sql
supabase test db supabase/tests/live_rider_markers_rls.sql
```

Expected: all pgTAP assertions pass.

- [ ] **Step 5: Commit the schema slice**

```powershell
git add ridegether_v2/supabase/migrations/20260925000000_play_compliance_deletion.sql ridegether_v2/supabase/tests/play_compliance_deletion.sql ridegether_v2/supabase/deploy/android_live_upgrade.sql
git commit -m "feat(backend): delete ended ride data transactionally"
```

### Task 2: Edge Function cleanup and account-deletion actions

**Files:**
- Create: `ridegether_v2/supabase/functions/ride-api-v2/identity_cleanup.ts`
- Create: `ridegether_v2/supabase/functions/ride-api-v2/identity_cleanup_test.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/handler.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/index.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/security_log.ts`
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/security_log_test.ts`

**Interfaces:**
- Consumes: Task 1 RPCs and cleanup queue; authenticated Supabase `User.is_anonymous`; `ride-avatars/<user-id>/avatar.jpg`.
- Produces: `delete_account` action with `{ endLedRides: boolean }`; `processPendingIdentityCleanup(userIds)`; unchanged public `end`, `leave`, and `join` action names.

- [ ] **Step 1: Add failing lifecycle and cleanup-worker tests**

Update the in-memory fake so membership records carry `leftAt` and `addMember` reactivates a matching inactive member. Replace the current fake `leaveRide` deletion with `leftAt = now`.

Add Edge Function tests that assert:

```ts
assertEquals(rejoined.members.filter((m) => m.userId === "rider-1").length, 1);
assertEquals(deps.atomicEndCalls, 1);
assertEquals(deps.cleanedRideIds, [ride.id]);
const rejectedDeletion = await handleRideApiAction(
  deps,
  { userId: "leader-1" },
  { action: "delete_account", endLedRides: false },
);
assertEquals(rejectedDeletion, {
  error: "leader_must_end_before_account_delete",
});
const riderDeletion = await handleRideApiAction(
  deps,
  { userId: "rider-1" },
  { action: "delete_account", endLedRides: false },
);
assertEquals(riderDeletion, { deletion: "complete" });
```

In `identity_cleanup_test.ts`, use a fake admin/storage/database adapter to prove that automatic cleanup deletes an anonymous user with no active ride, retains a linked user, defers a guest active elsewhere, removes the canonical avatar before Auth deletion, and preserves the queue with a redacted error when Storage/Auth fails.

- [ ] **Step 2: Run focused Deno tests and verify failure**

```powershell
deno test --allow-env --allow-read supabase/functions/ride-api-v2/identity_cleanup_test.ts supabase/functions/ride-api-v2/ride_api_contract_test.ts
```

Expected: FAIL because cleanup interfaces, `delete_account`, and inactive membership state are absent.

- [ ] **Step 3: Implement the cleanup worker**

Define focused interfaces in `identity_cleanup.ts`:

```ts
export interface PendingIdentityCleanup {
  userId: string;
  avatarPath: string | null;
  deleteLinkedAccount: boolean;
}

export interface IdentityCleanupDeps {
  getUser(userId: string): Promise<{ isAnonymous: boolean } | null>;
  hasActiveMembership(userId: string): Promise<boolean>;
  removeAvatar(path: string): Promise<void>;
  deleteAuthUser(userId: string): Promise<void>;
  finish(userId: string): Promise<void>;
  recordFailure(userId: string, reason: string): Promise<void>;
}
```

`processPendingIdentityCleanup` must re-read Auth state immediately before deletion. For automatic ride cleanup, it finishes linked users without deleting their avatar or Auth user. For anonymous users, it defers while an active membership exists; otherwise it deletes the canonical avatar, deletes Auth, and clears the queue. For explicit account deletion, `deleteLinkedAccount` permits deletion of a linked user after active-ride responsibilities have been resolved.

Log only event names, internal IDs, and error classes. Never log tokens, emails, OAuth payloads, or secret values.

- [ ] **Step 4: Wire the `end` and `delete_account` actions**

Extend `RideApiDeps` with:

```ts
endRide(rideId: string, userId: string): Promise<{
  ride: RideRecord;
  cleanupUserIds: string[];
}>;
deleteAccount(userId: string, endLedRides: boolean): Promise<{
  cleanupUserIds: string[];
}>;
processPendingIdentityCleanup(userIds: string[]): Promise<"complete" | "pending">;
```

`handleEnd` must return the captured ended ride even when identity cleanup remains queued. `handleDeleteAccount` must accept only literal boolean `endLedRides`, run the transactional preparation, process the queue, and return `{ deletion: "complete" }` or `{ deletion: "pending" }`.

In `index.ts`, keep token validation through `auth.getUser(token)` and construct all privileged adapters from the server-side service-role client. Do not expose service credentials to Flutter.

- [ ] **Step 5: Run the complete Edge Function suite**

```powershell
deno test --allow-env --allow-read supabase/functions/ride-api-v2
```

Expected: all tests pass, including the existing integrity, route, rate-limit, event, and security-log contracts.

- [ ] **Step 6: Commit the Edge Function slice**

```powershell
git add ridegether_v2/supabase/functions/ride-api-v2
git commit -m "feat(api): clean guest identities and delete accounts"
```

### Task 3: Account identity linking and session safety

**Files:**
- Create: `ridegether_v2/lib/features/account/domain/account_state.dart`
- Create: `ridegether_v2/lib/features/account/data/account_repository.dart`
- Create: `ridegether_v2/lib/features/account/application/account_controller.dart`
- Create: `ridegether_v2/test/account/account_controller_test.dart`
- Modify: `ridegether_v2/lib/features/auth/auth_bootstrap.dart`
- Modify: `ridegether_v2/lib/main.dart`
- Modify: `ridegether_v2/android/app/src/main/AndroidManifest.xml`

**Interfaces:**
- Consumes: `SupabaseClient.auth`, current `RideSessionController.state`, redirect URI `app.ridegether.mobile://login-callback`.
- Produces: `AccountController.state`, `linkGoogle()`, `linkEmail(String)`, `signInExistingEmail(String)`, and `signOutAfterDeletion()`.

- [ ] **Step 1: Write failing account-controller tests**

Use a fake repository and fake active-ride callback to cover:

```dart
expect(controller.state.isAnonymous, isTrue);
await controller.linkGoogle();
expect(repository.googleLinkCalls, 1);

repository.nextFailure = const AccountConflict();
await controller.linkGoogle();
expect(controller.state.errorCode, 'identity_in_use_active_ride');
expect(repository.signOutCalls, 0);
```

Also test verified email linking, invalid/blank email rejection, existing-email fallback only when no active ride exists, failed linking retaining the anonymous UUID, and auth-state changes stopping all guest prompts.

- [ ] **Step 2: Run the focused test and verify failure**

```powershell
flutter test test/account/account_controller_test.dart
```

Expected: FAIL because the account classes do not exist.

- [ ] **Step 3: Implement the account repository and controller**

Use these stable public methods:

```dart
abstract interface class AccountRepository {
  AccountState get current;
  Stream<AccountState> get changes;
  Future<void> linkGoogle({required String redirectTo});
  Future<void> linkEmail({required String email, required String redirectTo});
  Future<void> sendExistingAccountLink({required String email, required String redirectTo});
  Future<void> signOutLocal();
}
```

`SupabaseAccountRepository.linkGoogle` calls `auth.linkIdentity(OAuthProvider.google, redirectTo: redirectTo)`. Email upgrade uses `auth.updateUser(UserAttributes(email: email), emailRedirectTo: redirectTo)` so confirmation attaches email to the current anonymous UUID. Only the no-active-ride conflict path may sign out locally and call `signInWithOtp` for an already-existing email account.

Configure an Android browsable intent filter for the exact scheme/host and set `android:autoVerify="false"`. Add the same redirect URI to Supabase's allowed redirect list during manual environment configuration; OAuth client secrets remain only in Supabase/Google dashboards.

- [ ] **Step 4: Run account and auth bootstrap tests**

```powershell
flutter test test/account/account_controller_test.dart test/auth/auth_bootstrap_test.dart
```

Expected: PASS.

- [ ] **Step 5: Commit the identity slice**

```powershell
git add ridegether_v2/lib/features/account ridegether_v2/test/account ridegether_v2/lib/features/auth/auth_bootstrap.dart ridegether_v2/lib/main.dart ridegether_v2/android/app/src/main/AndroidManifest.xml
git commit -m "feat(auth): link guest accounts with Google or email"
```

### Task 4: Restrained sign-in encouragement

**Files:**
- Create: `ridegether_v2/lib/features/account/application/sign_in_prompt_controller.dart`
- Create: `ridegether_v2/lib/features/account/data/sign_in_prompt_store.dart`
- Create: `ridegether_v2/lib/features/account/presentation/sign_in_prompt_card.dart`
- Create: `ridegether_v2/test/account/sign_in_prompt_controller_test.dart`
- Create: `ridegether_v2/test/account/sign_in_prompt_card_test.dart`
- Modify: `ridegether_v2/lib/features/rides/presentation/home_screen.dart`
- Modify: `ridegether_v2/lib/core/navigation/app_router.dart`
- Modify: `ridegether_v2/pubspec.yaml`
- Modify: `ridegether_v2/pubspec.lock`

**Interfaces:**
- Consumes: Task 3 `AccountController`; local key `account_prompt_suppressed_until_v1`.
- Produces: one dismissible home card, 14-day suppression, and one display per process session.

- [ ] **Step 1: Add the persistence dependency**

```powershell
flutter pub add shared_preferences
```

Review `pubspec.yaml` and `pubspec.lock`; accept only the direct dependency and compatible transitive changes.

- [ ] **Step 2: Write failing prompt policy tests**

Inject a clock and in-memory store. Test anonymous first display, no second display in the same session, suppression through exactly 14 days, reappearance after the deadline, and permanent hiding after linking.

```dart
expect(await controller.shouldShow(isAnonymous: true), isTrue);
expect(await controller.shouldShow(isAnonymous: true), isFalse);
await controller.dismiss();
clock.advance(const Duration(days: 13));
expect(await freshController.shouldShow(isAnonymous: true), isFalse);
clock.advance(const Duration(days: 2));
expect(await anotherController.shouldShow(isAnonymous: true), isTrue);
```

The widget test must prove there is one home card and no modal, and that navigating to Create/Join does not generate another prompt.

- [ ] **Step 3: Run prompt tests and verify failure**

```powershell
flutter test test/account/sign_in_prompt_controller_test.dart test/account/sign_in_prompt_card_test.dart
```

Expected: FAIL because the prompt policy and widget do not exist.

- [ ] **Step 4: Implement the store, controller, and card**

The card copy is:

```text
Secure your account
Sign in to keep access if you reinstall RideGether or change phones.
```

Expose **Continue with Google**, **Use email**, and a close button. The home screen is the only automatic placement. Account actions use Task 3 and never appear over navigation, SOS, alerts, leave, or end flows.

- [ ] **Step 5: Run focused and existing home-flow tests**

```powershell
flutter test test/account test/rides/ride_flow_widget_test.dart test/app_smoke_test.dart
```

Expected: PASS.

- [ ] **Step 6: Commit the prompt slice**

```powershell
git add ridegether_v2/lib/features/account ridegether_v2/lib/features/rides/presentation/home_screen.dart ridegether_v2/lib/core/navigation/app_router.dart ridegether_v2/test/account ridegether_v2/pubspec.yaml ridegether_v2/pubspec.lock
git commit -m "feat(auth): add restrained account security prompt"
```

### Task 5: Account screen, privacy link, and deliberate deletion

**Files:**
- Create: `ridegether_v2/lib/features/account/presentation/account_screen.dart`
- Create: `ridegether_v2/test/account/account_screen_test.dart`
- Modify: `ridegether_v2/lib/features/rides/data/ride_api.dart`
- Modify: `ridegether_v2/test/rides/ride_api_test.dart`
- Modify: `ridegether_v2/lib/core/navigation/app_router.dart`
- Modify: `ridegether_v2/lib/features/rides/presentation/home_screen.dart`
- Modify: `ridegether_v2/lib/features/rides/presentation/live_ride_session_screen.dart`
- Modify: `ridegether_v2/test/rides/live_ui_test.dart`
- Modify: `ridegether_v2/pubspec.yaml`
- Modify: `ridegether_v2/pubspec.lock`

**Interfaces:**
- Consumes: Tasks 2–4; privacy URI `https://ridegether.netlify.app/privacy`; deletion URI `https://ridegether.netlify.app/delete-account`.
- Produces: `/account` route, `RideApi.deleteAccount({required bool endLedRides})`, explicit deletion confirmation, local sign-out/cache clearing after terminal deletion.

- [ ] **Step 1: Add the external-link dependency**

```powershell
flutter pub add url_launcher
```

- [ ] **Step 2: Write failing API and widget tests**

Add this API contract:

```dart
await api.deleteAccount(endLedRides: false);
expect(client.lastBody, {
  'action': 'delete_account',
  'endLedRides': false,
});
```

Widget tests must assert that Account exposes Google/email for guests, Privacy Policy and web deletion links, and a separate **Delete account** button. For an active leader, the deletion dialog must require **End ride and delete account**. For an active rider, it must say the rider will leave and their account data will be deleted.

Retain explicit regression assertions:

```dart
expect(find.textContaining('Delete account'), findsNothing);
expect(find.textContaining('delete your account'), findsNothing);
```

- [ ] **Step 3: Run focused tests and verify failure**

```powershell
flutter test test/account/account_screen_test.dart test/rides/ride_api_test.dart test/rides/live_ui_test.dart
```

Expected: FAIL because the route, screen, API action, and links do not exist.

- [ ] **Step 4: Implement Account and deletion flows**

Add an Account icon to Home and route it through GoRouter. Keep account deletion inside Account only. A successful `{ deletion: "complete" }` response signs out locally, clears avatar/session caches, and returns home. `{ deletion: "pending" }` keeps the account screen visible with a retry action and does not claim completion.

Open policy URLs with `LaunchMode.externalApplication`. If no browser can open the URL, show a visible error containing the public URL so the user can copy it.

- [ ] **Step 5: Run account, ride UI, and router tests**

```powershell
flutter test test/account test/rides/ride_api_test.dart test/rides/live_ui_test.dart test/rides/ride_flow_widget_test.dart
```

Expected: PASS, with normal Leave Ride and End Ride dialogs unchanged apart from tests that protect their wording.

- [ ] **Step 6: Commit the account UI slice**

```powershell
git add ridegether_v2/lib/features/account ridegether_v2/lib/features/rides ridegether_v2/lib/core/navigation/app_router.dart ridegether_v2/test/account ridegether_v2/test/rides ridegether_v2/pubspec.yaml ridegether_v2/pubspec.lock
git commit -m "feat(account): add privacy and account deletion controls"
```

### Task 6: Background-location prominent disclosure

**Files:**
- Create: `ridegether_v2/lib/features/navigation/presentation/background_location_disclosure.dart`
- Create: `ridegether_v2/test/navigation/background_location_disclosure_test.dart`
- Modify: `ridegether_v2/lib/features/navigation/application/location_permission_service.dart`
- Modify: `ridegether_v2/lib/features/navigation/domain/navigation_status.dart`
- Modify: `ridegether_v2/lib/features/navigation/application/navigation_session_controller.dart`
- Modify: `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart`
- Modify: `ridegether_v2/test/navigation/location_permission_service_test.dart`
- Modify: `ridegether_v2/test/navigation/navigation_session_controller_test.dart`
- Modify: `ridegether_v2/test/navigation/live_navigation_screen_test.dart`
- Modify: `ridegether_v2/test/ride_alerts/phone_ride_alert_integration_test.dart`

**Interfaces:**
- Consumes: foreground/background `permission_handler` states.
- Produces: `BackgroundLocationDisclosure.show(BuildContext) -> Future<bool>`, adapter `backgroundStatus()`, and `LocationPermissionResult.cancelled`.

- [ ] **Step 1: Write failing permission-order and disclosure tests**

Test these exact call sequences:

```dart
expect(adapter.calls, ['foreground', 'backgroundStatus', 'disclosure', 'backgroundRequest']);
expect(notNowAdapter.calls, ['foreground', 'backgroundStatus', 'disclosure']);
expect(grantedAdapter.calls, ['foreground', 'backgroundStatus']);
```

The widget test asserts the complete approved text is visible before any background request, **Continue** returns true, **Not now** returns false, and system-back dismissal also returns false.

- [ ] **Step 2: Run focused navigation tests and verify failure**

```powershell
flutter test test/navigation/location_permission_service_test.dart test/navigation/background_location_disclosure_test.dart test/navigation/navigation_session_controller_test.dart test/navigation/live_navigation_screen_test.dart
```

Expected: FAIL because there is no status probe, disclosure callback, or cancellation result.

- [ ] **Step 3: Implement permission sequencing**

Use this service boundary:

```dart
typedef RequestBackgroundLocationDisclosure = Future<bool> Function();

Future<LocationPermissionResult> ensureNavigationPermission({
  required RequestBackgroundLocationDisclosure requestDisclosure,
});
```

The service requests foreground permission, checks current background status, calls the disclosure only when background permission is still needed, and requests background permission only after `requestDisclosure()` returns true. Map false to `LocationPermissionResult.cancelled`; the navigation controller must stop without initializing Google Navigation or publishing location.

The dialog body must exactly match the approved disclosure in the spec. Use **Continue** and **Not now**, and do not combine it with sign-in, privacy, or unrelated consent text.

- [ ] **Step 4: Run focused and alert regression tests**

```powershell
flutter test test/navigation test/ride_alerts/phone_ride_alert_integration_test.dart
```

Expected: PASS; no navigation service call occurs after denial or cancellation.

- [ ] **Step 5: Commit the permission slice**

```powershell
git add ridegether_v2/lib/features/navigation ridegether_v2/test/navigation ridegether_v2/test/ride_alerts/phone_ride_alert_integration_test.dart
git commit -m "feat(android): disclose background location before permission"
```

### Task 7: Public privacy and account-deletion site

**Files:**
- Create: `ridegether_site/index.html`
- Create: `ridegether_site/app.js`
- Create: `ridegether_site/styles.css`
- Create: `ridegether_site/privacy/index.html`
- Create: `ridegether_site/delete-account/index.html`
- Create: `ridegether_site/delete-requested/index.html`
- Create: `ridegether_site/_redirects`
- Create: `ridegether_site/test/site_contract.test.mjs`
- Create: `ridegether_site/netlify.toml`
- Modify: `.gitignore`

**Interfaces:**
- Consumes: current public root behavior and `/?ride=<CODE>` share links; Netlify Forms build-time parser.
- Produces: static `/privacy`, `/delete-account`, success page, and Netlify form named `ridegether-account-deletion`.

- [ ] **Step 1: Capture the existing public share surface without secrets**

Read the currently deployed public `index.html`, `app.js`, and `styles.css`, record their SHA-256 hashes, and copy their public behavior into `ridegether_site`. Do not copy Netlify tokens, environment values, deployment metadata, or `.netlify/state.json`. Add `.netlify/` to `.gitignore`.

- [ ] **Step 2: Write the failing static-site contract test**

Use Node's built-in test runner to assert the root retains `RideGether`, `app.js` reads and generates the `ride` query parameter, `_redirects` does not add a `/ride/*` rewrite, the policy names RideGether and Ayushman Priyadarshi, and the deletion form has every Netlify field:

```js
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const deletePage = readFileSync(
  new URL("../delete-account/index.html", import.meta.url),
  "utf8",
);
assert.match(deletePage, /name="ridegether-account-deletion"/);
assert.match(deletePage, /data-netlify="true"/);
assert.match(deletePage, /name="form-name" value="ridegether-account-deletion"/);
assert.match(deletePage, /name="email"/);
assert.match(deletePage, /name="bot-field"/);
assert.match(deletePage, /action="\/delete-requested"/);
```

- [ ] **Step 3: Run the contract test and verify failure**

```powershell
node --test ridegether_site/test/site_contract.test.mjs
```

Expected: FAIL because the policy and deletion pages are absent.

- [ ] **Step 4: Implement the public pages and form**

The privacy page must state what RideGether collects, why precise/background location is required during active rides, who can see active-ride data, service-provider processing, no advertising use, end-of-ride deletion, account deletion, cleanup retries, security, contact details, and effective date.

The deletion page must let a visitor submit an email-based request without opening or reinstalling the app. Use a static POST form with `data-netlify="true"`, the exact hidden `form-name`, honeypot, consent checkbox, and `/delete-requested` action. State that ownership verification occurs before fulfillment and describe the data that will be deleted.

Keep the root and `/?ride=<CODE>` behavior unchanged. Preserve the current 404 for `/ride/:code`; do not invent a path-based share route. Limit `_redirects` to the new policy, deletion, and success pages. Do not add analytics or third-party trackers.

- [ ] **Step 5: Run local site checks**

```powershell
node --test ridegether_site/test/site_contract.test.mjs
Push-Location ridegether_site
netlify build
Pop-Location
```

Expected: contract PASS and a successful static Netlify build. Form registration is verified on the later approved draft deploy.

- [ ] **Step 6: Commit the reviewable site without deploying it**

```powershell
git add .gitignore ridegether_site
git commit -m "feat(web): add privacy and account deletion pages"
```

Stop before `netlify deploy`. The original authorization prohibits deployment; obtain explicit approval only after the local files and tests are reviewable.

### Task 8: Compliance documentation and Play Console worksheet

**Files:**
- Modify: `docs/pre-play-release-test-checklist.md`
- Modify: `.superpowers/sdd/2026-09-23-production-readiness/phase21-play-store-compliance.md`
- Modify: `docs/next-steps.md`
- Create: `docs/play-console-1.0.0+21-compliance-worksheet.md`

**Interfaces:**
- Consumes: final implemented behavior from Tasks 1–7.
- Produces: exact operator checklist for the privacy URL, deletion URL, Data safety form, Background Location Permissions Declaration, and video evidence.

- [ ] **Step 1: Write the compliance worksheet**

Include these exact public URLs and evidence fields:

```text
Privacy policy: https://ridegether.netlify.app/privacy
Account deletion: https://ridegether.netlify.app/delete-account
Declared background feature: active-ride live location and safety updates
Video maximum target length: 30 seconds
```

List every Data safety category that must be checked against code and SDK behavior: precise location, user IDs, email address, display name/profile photo, messages, SOS and ride events, route/navigation state, diagnostics, collection purposes, optionality, sharing, encryption in transit, deletion, and temporary cleanup records.

The video shot list must show app opening, the normal feature path, full disclosure, **Continue**, the Android runtime prompt, live ride behavior after RideGether is backgrounded, and the decline/retry path if requested by the active Play form.

- [ ] **Step 2: Update existing release checklists**

Mark the old phase blockers as implemented only when their tests pass. Add separate unchecked operator items for Netlify production deployment, Play Console URL entry, Data safety submission, declaration/video upload, internal tester access, and Play review. Keep Android Auto template changes blocked until the Play-installed vehicle test.

- [ ] **Step 3: Verify documentation consistency**

```powershell
rg -n "ridegether.netlify.app/(privacy|delete-account)|Data safety|Background Location|30 seconds|Android Auto" docs .superpowers/sdd/2026-09-23-production-readiness
git diff --check
```

Expected: both URLs and all four Play compliance items are present; no whitespace errors.

- [ ] **Step 4: Commit the compliance documentation**

```powershell
git add docs/pre-play-release-test-checklist.md docs/next-steps.md docs/play-console-1.0.0+21-compliance-worksheet.md .superpowers/sdd/2026-09-23-production-readiness/phase21-play-store-compliance.md
git commit -m "docs(play): add location and data safety submission checklist"
```

### Task 9: Full verification, security gate, and `1.0.0+21` artifact

**Files:**
- Modify: `ridegether_v2/pubspec.yaml`
- Modify: `ridegether_v2/pubspec.lock`
- Update only if generated by the existing release process: Android version metadata derived from Flutter.

**Interfaces:**
- Consumes: all implementation tasks and local ignored release configuration.
- Produces: verified source commits and a private signed/obfuscated `1.0.0+21` AAB with symbols outside Git.

- [ ] **Step 1: Bump the app version with a failing contract check**

First assert the old value is still present:

```powershell
Select-String -LiteralPath pubspec.yaml -Pattern '^version: 1\.0\.0\+21$'
```

Expected: no match. Change `version: 1.0.0+20` to `version: 1.0.0+21`, then rerun and expect one match.

- [ ] **Step 2: Run formatting and static analysis**

```powershell
dart format --output=none --set-exit-if-changed lib test
flutter analyze
deno fmt --check supabase/functions/ride-api-v2
deno lint supabase/functions/ride-api-v2
```

Expected: all commands exit 0.

- [ ] **Step 3: Run the full automated suites in visible PowerShell**

```powershell
flutter test
deno test --allow-env --allow-read supabase/functions/ride-api-v2
supabase db reset
supabase test db
cd android
.\gradlew.bat test lint
```

Expected: Flutter, Deno, pgTAP, Android unit, and Android lint checks pass. Return to `ridegether_v2` after Gradle completes.

- [ ] **Step 4: Run a redacted security scan before committing/building**

Use the established Gitleaks installation with redaction against the working tree, staged changes, and reachable history. Verify ignored real files remain untracked:

```powershell
$gitleaks = Join-Path $env:TEMP 'ridegether-security-audit\gitleaks.exe'
& $gitleaks dir --redact --no-banner .
& $gitleaks git --redact --no-banner --log-opts='--all' .
git check-ignore -v android/app/secrets.properties android/key.properties ios/Flutter/Secrets.xcconfig supabase/.temp
git status --short --ignored
```

Expected: no unredacted secret finding; `.jks`, `.keystore`, `.env`, real secrets, `.netlify`, build output, caches, and generated artifacts remain ignored and unstaged.

- [ ] **Step 5: Commit the version and verification metadata**

```powershell
git add pubspec.yaml pubspec.lock
git commit -m "chore(release): prepare Android 1.0.0+21"
```

- [ ] **Step 6: Build the release bundle in visible PowerShell**

Use the existing ignored `config/android.local.json`, upload keystore configuration, and an external symbols directory:

```powershell
$artifactRoot = Join-Path $env:USERPROFILE 'RideGetherReleaseArtifacts\1.0.0+21'
New-Item -ItemType Directory -Force -Path $artifactRoot | Out-Null
flutter build appbundle --release --obfuscate --split-debug-info=(Join-Path $artifactRoot 'dart-symbols') --dart-define-from-file=config/android.local.json
Copy-Item -LiteralPath 'build\app\outputs\bundle\release\app-release.aab' -Destination (Join-Path $artifactRoot 'ridegether-1.0.0+21.aab')
Copy-Item -LiteralPath 'build\app\outputs\mapping\release\mapping.txt' -Destination (Join-Path $artifactRoot 'mapping.txt')
Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $artifactRoot 'ridegether-1.0.0+21.aab')
```

Expected: build succeeds; AAB, Dart symbols, mapping, and SHA-256 exist outside Git. Do not print signing passwords or configuration contents.

- [ ] **Step 7: Verify branch state and push without force**

```powershell
git diff --check
git status --short
git log --oneline --decorate -10
git push -u origin feat/live-rider-markers
```

Expected: only intentional local ignored files remain; push succeeds without force.

### Task 10: Manual preview and Play configuration gates

**Files:**
- Update after evidence is collected: `docs/play-console-1.0.0+21-compliance-worksheet.md`

**Interfaces:**
- Consumes: reviewed website files and final `1.0.0+21` AAB.
- Produces: a reviewed Netlify preview, production URLs, completed Play forms, and a replacement internal-test draft. Each external action has its own approval gate.

- [ ] **Step 1: Request approval for a Netlify draft preview**

After approval, link the existing site without exposing tokens and run:

```powershell
netlify status
netlify deploy --dir=ridegether_site
```

Record only the preview URL and deploy ID. Test root, `/?ride=TEST-CODE`, the unchanged 404 for `/ride/TEST-CODE`, `/privacy`, `/delete-account`, form submission, and `/delete-requested`. Do not use `--prod`.

- [ ] **Step 2: Request approval for the production website deploy**

Only after the preview is accepted, run the reviewed production deploy. Verify the two final URLs return HTTP 200 and that a deletion form submission appears in Netlify Forms without exposing the submitted email in logs or documentation.

- [ ] **Step 3: Complete Supabase provider configuration**

Enable manual identity linking, configure Google provider credentials, configure email magic links, and allow `app.ridegether.mobile://login-callback`. Keep OAuth secrets in the provider dashboard. Manually validate guest UUID preservation and existing-account conflict behavior.

- [ ] **Step 4: Complete Play Console compliance forms**

Enter the privacy-policy URL and account-deletion URL, audit and submit Data safety answers, complete the Background Location Permissions Declaration for the single core active-ride safety feature, and attach the short demonstration video from the final build.

- [ ] **Step 5: Request approval to replace the `+20` internal draft**

After approval, upload `ridegether-1.0.0+21.aab`, replace the unpublished `+20` draft, and save the `+21` release as a draft. Do not roll it out until the user separately approves internal-test rollout.

- [ ] **Step 6: Validate the Play-installed build**

After rollout approval and Play processing, install through the tester opt-in link. Validate phone maps/navigation, guest leave/rejoin, account linking/deletion, disclosure ordering, background ride behavior, and the real motorcycle Android for Cars display. Keep templates unchanged while recording the result.
