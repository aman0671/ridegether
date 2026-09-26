# RideGether Play Compliance, Account Linking, and Data Deletion Design

**Date:** 2026-09-25 (revised 2026-09-26)

**Status:** Approved

**Target release:** Android `1.0.0+22`

## Purpose

Prepare RideGether for Google Play testing by adding the missing background-location disclosure, durable account linking, account deletion, and public privacy/deletion pages. Preserve guest access while encouraging riders to secure their identity without repetitive prompts.

This design keeps `ride-api-v2` as the only live Edge Function. It does not change Android Auto templates, publish a Play release, deploy a production website, or implement the proposed iOS GitHub Actions workflow.

## Product decisions

- Riders may continue as guests.
- Android supports Google sign-in and email magic-link sign-in.
- Linking an identity should upgrade the current anonymous Supabase user so its UUID and active-ride access remain stable.
- Sign-in encouragement is quiet, dismissible, and excluded from active navigation, alerts, SOS, and ride-exit flows.
- Leaving an active ride preserves the rider's membership and ride information so the same identity can rejoin.
- Ending a ride deletes the ride and its ride-scoped data. Temporary guest identities associated with that ride are then deleted. Linked accounts remain.
- Leaving or ending a ride never asks the rider whether to delete their account.
- Anonymous guests do not see account-deletion controls. Their temporary identities are cleaned up with ended rides.
- Deliberate account deletion is available to linked Google/email accounts through Account settings or the authenticated public deletion page.
- A regular rider may leave a ride and delete their linked account. A leader must end the ride first, then delete the account as a separate action. Leadership transfer is deferred.
- Public policy pages use the developer identity **Ayushman Priyadarshi** and contact address **ayushmanintel@gmail.com**.

## Identity model

### Guest session

The existing anonymous Supabase session is the guest identity. Its authenticated user UUID remains the stable key for ride membership.

A guest can leave and rejoin the same active ride from the same app installation. Leaving changes membership state to inactive; it does not delete or replace the membership row. Rejoining with the same user UUID reactivates that row rather than inserting a duplicate. The rider regains the state that still exists for that active ride, including profile presentation, messages, alerts, acknowledgments, and current route state.

An anonymous identity is stored locally by the Supabase session. Clearing application data, uninstalling the app, or changing devices can make that identity unrecoverable. The UI explains this once without promising cross-device guest recovery.

The product describes this as a guest session rather than an account. Anonymous guests do not see **Delete account** in the app or on the public deletion page. Their ride-scoped data remains available for same-installation rejoin while the ride is active and is deleted by the ride-end cleanup. Eligible temporary Auth identities are deleted by the same cleanup process.

### Linking Google or email

Google and email magic-link actions first attempt to link the chosen identity to the current anonymous user. Successful linking preserves the existing UUID and therefore requires no ride-membership migration.

If the selected identity already belongs to another Supabase user:

- When the guest has no active ride, the app may discard the unused anonymous session and sign in to the existing linked account.
- During an active ride, the app does not switch identities. It explains that the rider must finish or leave the ride before using that existing account. This prevents an ambiguous transfer of leader or member authority.

The implementation must enable and configure Supabase manual identity linking before exposing this flow. OAuth return URLs and email magic-link redirects must use approved RideGether deep links.

### Sign-in encouragement

The home screen contains one dismissible account-security card for anonymous users. It offers Google and email actions and explains that signing in protects access after reinstalling or changing devices.

Prompt rules:

- At most one sign-in prompt is shown in a session.
- Dismissing the home card suppresses it for at least 14 days on that installation.
- The Account screen always exposes sign-in actions, but opening it does not create another reminder.
- No sign-in modal or card interrupts joining, navigation, messaging, alerts, SOS, leaving, or ending a ride.
- All encouragement stops immediately after identity linking succeeds.

## Ride lifecycle and deletion

### Leave ride

`leave` authorizes the caller and marks their membership inactive. It preserves the membership and ride-scoped records while the ride remains active. A subsequent `join` from the same user UUID reactivates the existing membership.

The Leave Ride confirmation refers only to leaving. It contains no account-deletion language or controls.

### End ride

Only the current ride leader may invoke `end`. The action deletes the ride and all ride-scoped data, including:

- current and historical rider locations retained by the active ride;
- messages and message sound state;
- SOS alerts and acknowledgments;
- navigation alerts and offline acknowledgments;
- selected and alternative routes;
- member state and ride-specific profile/avatar references;
- pending ride synchronization records; and
- the ride record itself.

The End Ride confirmation refers only to ending the ride and deleting its ride data. It does not ask whether to delete the user's account.

Database deletion is performed in a transaction invoked by `ride-api-v2`. Foreign-key order and cascade behavior must be verified against the current schema before the migration is written.

After the transaction commits, `ride-api-v2` removes ride-owned Storage objects and deletes anonymous Auth users that belonged to the ended ride. Linked Google/email users are retained, although their ended-ride records are deleted.

Auth and Storage operations cannot share the database transaction. Cleanup therefore uses an idempotent pending-cleanup record containing only the minimum internal identifiers required to retry failed deletions. The function attempts cleanup immediately and deletes the pending record after success. Retrying must be safe and must not affect a newer ride or linked account.

If an anonymous rider participates in more than one active ride, their Auth user must not be deleted until no active ride still references that identity. The current product should normally allow one active ride, but the backend enforces this safety rule independently of the client.

## Deliberate account deletion

Account deletion is a separate action for linked Google/email accounts under Account settings. It is never presented to anonymous guests and is never presented by Leave Ride or End Ride.

The screen provides a plain-language consequence summary and an explicit final confirmation. The authenticated client calls a new `delete_account` action on `ride-api-v2`; clients never receive service-role credentials.

For a non-leader member in an active ride, deletion first makes that membership inactive, removes or anonymizes that rider's identifiable active-ride content, removes owned Storage objects, and deletes the Auth user. Shared non-identifying system events may remain only when required to keep the active ride consistent.

An active ride leader cannot leave or delete their account. The app and website explain that the leader must return to the normal ride flow and end the ride first. After the end action completes, the leader may open account deletion and delete the linked account separately. There is no combined **End ride and delete account** action. The existing backend continues to reject `delete_account` with `endLedRides: false` while the caller leads an active ride; clients do not send `endLedRides: true`.

The backend deletion order is:

1. authenticate the caller and resolve active-ride responsibilities;
2. remove owned Storage objects;
3. transactionally delete or anonymize personal database records;
4. delete the Supabase Auth user; and
5. return a terminal result that signs the local client out and clears cached personal data.

The operation is idempotent. Repeated calls return a safe terminal response when the account is already removed.

## Public privacy and deletion pages

The existing `https://ridegether.netlify.app` root is a legacy prototype rather than the RideGether product. Preserve it during this compliance change to avoid an unrelated production-site replacement, but do not add or expand web ride functionality. Its deployed query behavior reads `/?ride=<CODE>`; `/ride/:code` is not a deployed public route and currently returns 404. Do not add a `/ride/*` rewrite as part of this compliance work. Add:

- `/privacy`, containing the final public privacy policy; and
- `/delete-account`, containing an authenticated self-service deletion flow for linked accounts when the app is unavailable.

The app exposes a clearly labeled Privacy Policy link that opens `https://ridegether.netlify.app/privacy`. The same URL is entered in the Play Console privacy-policy field. The page must be publicly accessible without authentication, served as a normal non-editable web page rather than a PDF, and remain available throughout review and distribution.

The privacy policy accurately describes:

- account identifiers and optional profile data;
- precise foreground and background location during an active ride;
- messages sent through RideGether's in-ride chat, ride alerts, SOS events, acknowledgments, and route state; the policy explicitly states that RideGether does not access WhatsApp, SMS, or messages from other applications;
- sharing only with authorized participants in the same active ride and necessary service providers;
- no advertising use of location data;
- deletion when a ride ends, account-deletion behavior, and narrowly scoped cleanup retries; and
- the developer name and support/privacy email listed above.

The public deletion page does not use a manual support-request form. It offers Google sign-in and email magic-link sign-in through Supabase Auth. Email sign-in sets account creation off so an unknown address cannot create and immediately delete an unrelated empty account. Google and email redirects return only to approved RideGether deletion-page URLs.

After authentication, the page identifies whether the Supabase user has a linked Google/email identity. It never treats an anonymous session as a deletable account. The rider receives a plain-language consequence summary and an explicit final confirmation, then the page calls the existing authenticated `delete_account` action on `ride-api-v2` with `endLedRides: false`. Clients never receive service-role credentials.

A regular rider receives a terminal success or pending-cleanup result and is signed out locally after the backend reaches a terminal state. If the caller leads an active ride, the backend rejects deletion and the page tells the leader to end the ride in the app before returning. The public page never ends a ride, transfers leadership, or combines ride ending with account deletion.

Enter `https://ridegether.netlify.app/delete-account` in the Play Console account-deletion URL field. The page must let a linked-account user authenticate and complete deletion without reinstalling or reopening RideGether. The page remains publicly reachable without authentication; authentication is required only before account-specific details or deletion controls are shown.

The captured website source is maintained in `ridegether_site`, and the existing Netlify site is linked for draft previews. Website changes require review in a protected preview deployment before any production deploy. The eventual `/privacy` and `/delete-account` production routes must be publicly reachable for Play review even when other preview or site access controls are enabled.

## Background-location disclosure

The foreground permission request remains first. When background location is needed and has not already been granted, RideGether shows an in-app prominent disclosure before opening the Android system permission UI.

Disclosure text:

> RideGether collects location data to provide live rider positions, route progress, and ride safety alerts during an active ride, even when the app is closed or not in use. Your location is shared only with riders in the same active ride and is not used for advertising.

The disclosure provides **Continue** and **Not now** actions:

- **Continue** opens the appropriate Android permission UI.
- **Not now** stops the navigation/start action that requires background tracking and leaves the user in a safe app state.

The disclosure is skipped when the required permission is already granted. Denials are respected; RideGether does not immediately repeat the disclosure or permission request. Any later retry begins from a deliberate user action that requires background tracking.

## Play Console compliance checklist

Complete these items against the final `1.0.0+22` behavior before submitting the Play release for review:

- **Background Location Permissions Declaration:** Declare one core feature that requires `ACCESS_BACKGROUND_LOCATION` and explain why that feature cannot work without background access. Keep the declaration consistent with the application, prominent disclosure, privacy policy, and store listing.
- **Background-location demonstration video:** Record the final Android build opening RideGether, following the normal flow to the complete prominent disclosure, choosing both the consent and decline paths as required by the form, showing the Android runtime permission prompt, and demonstrating the declared ride-safety/location feature while the app is in the background. Target 30 seconds or less and provide an accessible YouTube or Google Drive link accepted by Play Console.
- **Data safety form:** Audit the final application and bundled SDK behavior, then declare collection, use, optionality, sharing, security, retention, and deletion for precise location, account identifiers, profile data, RideGether in-ride chat messages, SOS and ride information, and any other collected data. Answers must match the implemented behavior and privacy policy; the privacy policy does not replace this form.
- **Account-deletion URL:** Enter `https://ridegether.netlify.app/delete-account` in the designated Play Console field and confirm that a visitor can authenticate with Google or email and complete linked-account deletion without being sent back to the app.
- **Privacy-policy URL:** Enter `https://ridegether.netlify.app/privacy` in the Play Console privacy-policy field, link the same page from inside RideGether, and confirm that it is public, active, non-editable, clearly labeled, and describes foreground and background location handling.

Official policy references:

- [Understanding location in the background permissions](https://support.google.com/googleplay/android-developer/answer/9799150?hl=en)
- [Best practices for prominent disclosure and consent](https://support.google.com/googleplay/android-developer/answer/11150561?hl=en)
- [Google Play User Data policy](https://support.google.com/googleplay/android-developer/answer/10144311?hl=en)
- [Understanding Google Play's app account deletion requirements](https://support.google.com/googleplay/android-developer/answer/13327111?hl=en)

## API and database boundaries

`ride-api-v2` remains the only deployed Edge Function. Its action dispatcher gains the minimum new authenticated actions required for account deletion and cleanup recovery. Existing `leave`, `join`, and `end` behavior is changed behind their current public action names where practical.

Database migrations provide transactional helpers and cleanup tracking. All helpers validate the authenticated caller or are callable only by the Edge Function's privileged server path. Row-level security remains the default boundary for client access.

The implementation must inspect the exact current tables, foreign keys, Storage buckets, and policies before naming migration functions or deletion order. No service-role key, provider secret, signing credential, or real Google API key is added to source control.

## Failure handling

- A failed identity link leaves the original anonymous session and ride access intact.
- A conflicting existing identity never transfers an active ride implicitly.
- A failed `leave` or `end` keeps the current UI state until the backend confirms the transition.
- A committed ride deletion is terminal even if later Auth/Storage cleanup needs retrying.
- Cleanup retries operate only on captured anonymous user IDs and ride-owned objects, and re-check that an identity has not become linked or active elsewhere.
- An anonymous guest never sees account-deletion controls; ride-end cleanup remains responsible for eligible temporary identities.
- A regular rider's linked-account deletion deactivates their active membership before personal cleanup.
- A leader's deletion attempt is rejected until the leader ends the ride through the normal ride flow.
- Failed web authentication or deletion leaves the linked account and active ride state unchanged.
- Account deletion clears local caches only after the backend reaches a terminal state; an already-deleted account is also terminal.
- Permission denial never starts background tracking.

## Test strategy

Implementation follows test-driven development. Focused failing tests are added before production changes.

Flutter tests cover:

- guest home-card visibility, dismissal, 14-day suppression, and one-prompt-per-session behavior;
- no prompt in active navigation, SOS, leave, or end flows;
- successful Google/email linking while retaining the user identity;
- safe handling of an already-owned identity during an active ride;
- foreground permission followed by disclosure and then background permission;
- **Not now**, denial, already-granted, and retry paths;
- separation of Leave Ride, End Ride, and Delete Account confirmations; and
- absence of Delete Account for anonymous guests;
- removal of the combined leader end-and-delete action, with guidance to end the ride first; and
- local sign-out/cache clearing after terminal account deletion.

Website tests cover:

- privacy-policy wording that limits messages to RideGether's in-ride chat and excludes WhatsApp, SMS, and other applications;
- Google and email-magic-link entry points without anonymous sign-in or automatic account creation;
- approved authentication return URLs and session restoration on `/delete-account`;
- explicit confirmation before calling `delete_account` with `endLedRides: false`;
- regular-rider complete and pending-cleanup results;
- leader rejection with instructions to end the ride in the app first;
- terminal sign-out and deletion-success state; and
- absence of the former unauthenticated Netlify support-request form.

Edge Function and database tests cover:

- leave followed by rejoin reactivating one membership without duplication;
- authorization of leave, end, and account deletion;
- complete ride-scoped deletion on end;
- retention of linked accounts and deletion of eligible guest accounts;
- protection of a guest identity referenced by another active ride;
- idempotent end, cleanup retry, and account deletion;
- leader account-deletion handling; and
- Storage cleanup ordering and failure recovery.

Android checks cover manifest permissions, the disclosure contract, release lint/unit tests, and a release app bundle build with obfuscation and split debug information. Existing Flutter and `ride-api-v2` suites must remain green.

Manual validation covers guest leave/rejoin, Google linking, email magic-link linking, permission denial/retry, end-of-ride cleanup, in-app linked-account deletion, public Google/email deletion, regular-rider deletion during an active ride, leader rejection until the ride is ended, and installation through Play internal testing. The Play-installed build is then used for real-vehicle Android for Cars template validation without changing templates beforehand.

## Delivery sequence

1. Approve this revision and write a detailed implementation plan for the post-`+21` changes.
2. With failing Flutter tests first, hide account deletion from anonymous guests and replace the leader's combined end-and-delete action with instructions to end the ride first.
3. With failing website contract tests first, clarify the privacy-policy message scope and replace the manual deletion form with Google/email authenticated self-service deletion.
4. Verify the existing `delete_account` backend contract for regular riders, leaders, terminal success, and pending cleanup; change backend code only if a failing contract test proves it necessary.
5. Configure approved Supabase Google and email return URLs for the draft and eventual production deletion page without exposing provider secrets.
6. Produce a protected Netlify draft preview and manually validate both authentication methods, regular-rider deletion, leader rejection, success, retry, and sign-out states.
7. Run focused and full Flutter, website, Android, Edge Function, and security checks.
8. Prepare Android `1.0.0+22` and its signed, obfuscated AAB only after all pre-release gates pass; retain private symbols outside Git.
9. Deploy the public compliance pages, update Play Console declarations and replace any existing Play draft only after the corresponding explicit approval. Do not roll out, publish, merge, force-push, or create a production release without authorization.

## Deferred work

- The manually triggered, unsigned macOS iOS simulator workflow remains a proposal only.
- CarPlay remains a separate Apple-entitlement project.
- Android Auto templates remain unchanged until a Google Play-installed build is tested on the real vehicle display.
- Production Play rollout remains subject to the personal-account testing requirements and later release approval.
