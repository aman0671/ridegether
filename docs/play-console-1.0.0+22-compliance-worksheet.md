# Play Console 1.0.0+22 Compliance Worksheet

Date prepared: 2026-09-26
Status: Code evidence is documented. Production Play submission, tester access, and Play review are not complete.

## Public URLs And Declared Feature

| Play Console field | Exact value | Evidence/status |
|---|---|---|
| Privacy policy URL | `https://ridegether.netlify.app/privacy` | Published with Netlify deploy `6ab76f60c138327e609b9962`; public route returned 200. Uses the phrase "RideGether group messages" consistently. |
| Account deletion URL | `https://ridegether.netlify.app/delete-account` | Published with Netlify deploy `6ab76f60c138327e609b9962`; public route returned 200 and contains the expected self-service controls/scripts. Authenticated email deletion was previously verified end-to-end on the protected `account-delete-preview` draft against the live backend. |
| Background location feature | Active-ride live location and safety updates | Task 6 (of the earlier `+21` sequence) permission order and disclosure are covered by passing tests. Final Play-installed device behavior remains unverified. |
| Background-location video target | 30 seconds maximum target length | Video has not been recorded or uploaded. |

The public site's root/share behavior remains query based: `/?ride=<CODE>`. The production root and query-share routes returned 200; `/ride/:code` remains unsupported and returned 404. No web ride functionality was added to the legacy root.

## Account Deletion Model (Revised)

- Anonymous guests do not see account-deletion controls in the app; their identities are cleaned up when the ride ends.
- Linked (Google or email) regular riders may delete their account from Account settings or the public deletion page.
- An active ride leader cannot leave or delete their account; the app and the public deletion page instruct the leader to end the ride through the normal ride flow first, then delete separately. There is no combined "end ride and delete account" action.
- `ride-api-v2`'s `delete_account` action accepts only the literal `endLedRides: false`; every other value is rejected before any cleanup or ride-ending occurs (verified by Edge Function contract tests).
- The public deletion page (`/delete-account`) offers Google sign-in and an email magic link (`shouldCreateUser: false`, so an unrecognized address never creates or deletes an unrelated account) using a Supabase browser client with a dedicated storage key, separate from the legacy root's session. It never calls `signInAnonymously`.
- Deletion outcomes handled: immediate completion, pending cleanup (retryable), leader-blocked (with in-page guidance to end the ride in the app first), and safe local sign-out after a confirmed terminal result.

## Data Safety Audit Draft

These are implementation facts for the operator's SDK/code review, not submitted Play Console answers. Verify all bundled SDK behavior and the live production configuration before selecting or submitting answers.

| Category | Collection and purpose | Optionality | Sharing | Security, retention, deletion, and follow-up |
|---|---|---|---|---|
| Precise location | Device location and route progress support navigation, live rider positions, and ride safety during an active ride. Background location permits updates while RideGether is closed or not in use during that ride. | Location permission can be declined. Navigation requiring background access stops on denial, Not now, or system-back dismissal. | Authorized members of the same active ride; Supabase ride services and Google Maps/Navigation services process data needed to provide the feature. | Requests use HTTPS. Ride-end database tests assert location snapshots are deleted. Audit Google SDK collection/retention and production settings before submission. |
| User IDs | A persistent anonymous Supabase user ID is created for guest identity, ride membership, and account operations. | Created for app use; account linking is optional. | Supabase Auth/backend. Ride participants see member-facing profile data, not a promise of public user-ID display. | Account deletion queues identity cleanup; pending rows may temporarily retain the ID until cleanup completes. Verified empty after a completed test deletion. |
| Email address | Collected only when a guest chooses email linking, or when a linked user authenticates on the public deletion page. | Optional; not required to continue as a guest. | Supabase Auth and email delivery provider. Not shown to other riders by this feature. | Account deletion removes the Auth identity after backend preparation and cleanup; verify provider-side mail logs/retention before the Data safety answer. |
| Display name and profile photo | Display name identifies ride members; optional avatar personalizes the ride. | Name is required to create/join a ride; photo is optional. | Display name/photo are visible to authorized participants in the same ride. Supabase Storage processes avatar objects. | Account deletion removes owned avatar objects; ride-end cleanup removes ride-scoped membership/content. Verify provider retention. |
| RideGether group messages | User-entered ride messages support group coordination. | Optional user action. | Members of the same ride and the backend/storage services that provide the feature. | Database tests cover message deletion when a ride ends. No advertising use. |
| SOS and ride events | User-triggered SOS, acknowledgements, and safety events support rider response and coordination. | SOS/events are user initiated; not required for ordinary app use. | Participants in the same active ride and the backend. SOS alerts do not dispatch emergency services. | Tests cover deletion of ride events/acknowledgements and route-summary cache on ride end. No automatic emergency-service calling. |
| Route and navigation state | Origin/destination, travel mode, selected route, ride status, and route progress support navigation and group coordination. | A route is needed for navigation; navigation can be declined while other app features remain available. | Ride participants receive ride-relevant state; Google Maps Platform and Supabase process requests needed to provide maps/navigation. | Ride-end cleanup deletes routes and ride-scoped records in the tested database path. Verify Google SDK processing/retention separately. |
| Diagnostics and security signals | Navigation crash-stage details are stored/read through the native diagnostics channel for local troubleshooting. Play Integrity tokens support protected create operations; backend security logs record safe error classes. | Diagnostics/Integrity behavior depends on platform and protected operation; inspect release SDK behavior. | Local diagnostic display; Google Play Integrity and backend processing where enabled. Do not claim no SDK telemetry until the SDK audit is complete. | No client transmission of the previous native crash trace was found in the inspected flow. Verify Google Navigation/Maps/Integrity SDK collection and retention. |
| Purpose limitation | Core purposes are account/ride operation, navigation, active-ride location sharing, rider safety, and abuse prevention. | Data tied to an optional feature is collected when that feature is used; required fields/permissions are identified above. | Same-ride participants and necessary service providers. No advertising or sale of location data. | Confirm Play Console purpose labels align with the current questionnaire; do not claim advertising use. |
| Sharing | Active-ride information is shared only with authorized participants in that active ride and necessary service providers. | Applies when a rider joins/uses an active ride. | Supabase, Google Maps Platform, and Netlify process data for their respective app/site functions; ride information is participant-scoped. | Verify current provider SDK disclosures and production access policies before submission. |
| Encryption | App/backend requests use HTTPS; Android cleartext traffic is disabled. | Applies to networked app functions. | Service-provider transport and storage controls also apply. | In-transit encryption is supported by the app's HTTPS-only configuration. Verify encryption at rest and each provider/SDK's security controls; do not infer this solely from app code. |
| Deletion and retention | Ride-end cleanup removes ride-scoped locations, routes, events, acknowledgements, and messages covered by the backend tests. Account deletion removes/anonymizes account-linked data and owned avatar storage after the deletion operation completes. | A linked user may request account deletion in Account settings or the public deletion page. | The public page authenticates the requester directly (Google/email); it is not an unauthenticated support-request form. | The `delete_account` action returns `complete`, `pending` (retryable), or a leader-blocked result; the app/website clears local session state only after a terminal result. Verified against the live backend on a disposable test account. |
| Temporary cleanup records | Private cleanup queue stores user ID, avatar path, linked-account deletion flag, source ride ID, request time, attempt count, and a safe error class to retry Auth/Storage removal. | Created only when ride/account cleanup requires asynchronous identity cleanup. | Service-role-only backend cleanup worker; not exposed to riders. | Queue row is removed after cleanup completes; verified empty (0 rows) after a completed production test deletion. |

### Required Operator Review Before Submission

- Verify the current Play Data safety questionnaire against the production build and every bundled SDK, especially Google Maps/Navigation/Places, Supabase, and Play Integrity.
- Confirm which account and location categories the live form treats as collected, shared, optional, encrypted in transit/at rest, and deletable.
- Confirm provider-side retention and diagnostics/telemetry rather than inferring from client code.
- Record the date and evidence only after the form is actually completed; no submission is claimed here.

## Background Location Declaration And Video

**Declared feature:** active-ride live location and safety updates.

Background location is used to continue live rider positions, route progress, and ride safety updates during an active ride when the app is not visible. Foreground permission is requested first. If background location is not already granted, RideGether shows the full in-app disclosure before the Android permission request. Continue proceeds to the system permission prompt; Not now, system-back, or denial stops navigation/location publishing. A later attempt must start from a deliberate user action.

**Approved disclosure:**

> RideGether collects location data to provide live rider positions, route progress, and ride safety alerts during an active ride, even when the app is closed or not in use. Your location is shared only with riders in the same active ride and is not used for advertising.

**Video:** target no more than 30 seconds. Record from the final Play-installed build. Suggested shot list:

1. Open RideGether and enter the normal active-ride navigation flow.
2. Show the complete prominent disclosure text.
3. Choose Continue and show the Android background-location runtime prompt.
4. Grant permission, start/continue a ride, and background the app to show live ride behavior.
5. If the active Play form requires a decline path, repeat the flow and show Not now (or system-back), safe stop, then a later deliberate retry.
6. Keep sign-in, privacy, and deletion content out of the disclosure demonstration.

**Evidence status:** code and widget/service ordering tests pass. Video capture, Play declaration entry, physical permission prompt, and Play-installed background ride verification are pending.

## Backend And Website Evidence (This Sequence)

| Area | Evidence | Status |
|---|---|---|
| `ride-api-v2` deletion invariant | Contract test: `endLedRides: true` is rejected (`invalid_end_led_rides`) without ending any ride; leader `false` returns `leader_must_end_before_account_delete`. Full Edge suite 129/129 passing. Deployed to production as function version 15. | Implemented, tested, and deployed. |
| Flutter Account screen | Deletion help/button hidden for anonymous guests; leader sees non-destructive "end the ride first" guidance with no API call; linked non-leader confirms and always sends `endLedRides: false`; screen rebuilds immediately after identity linking. 55/55 focused tests passing; `flutter analyze` clean. | Implemented and tested. |
| Public deletion page | Google/email self-service shell, dependency-injected state machine (`deletion_controller.mjs`), normalized Edge Function adapter (`delete_api.mjs`), and wired browser entry (`app.js`) with a dedicated Supabase storage key. 39/39 website Node tests passing. | Implemented and tested; manually verified end-to-end on the protected draft against the live production backend. |
| Database migration | `20260925000000_play_compliance_deletion.sql` creates `private.pending_identity_cleanup` and the `ride_api_v2_prepare_account_deletion` / `ride_api_v2_get_pending_identity_cleanup` RPCs. | Applied to production; confirmed present via read-only queries. |
| Manual end-to-end validation | Disposable dashboard-created test account: Google path correctly surfaces "provider not enabled" (Google intentionally left disabled); email magic link received and used to sign in; deletion completed (`"Your account has been deleted."`); cleanup queue confirmed at 0 rows afterward; `/ride/TEST-CODE` remained unsupported (401 on the protected draft) throughout. | Passed on production backend via protected Netlify draft `account-delete-preview`. |

## Operator Checklist: Remaining Items

- [ ] Enable and configure Google sign-in in Supabase Auth when ready (currently disabled; email-only in production for now).
- [x] Deploy the approved site to production; root/query-share, `/privacy`, and `/delete-account` returned 200, while `/ride/TEST-CODE` returned 404. The public authenticated deletion flow remains a manual live-account validation gate.
- [ ] Enter the privacy-policy URL in Play Console.
- [ ] Enter the account-deletion URL in Play Console as a separate item.
- [ ] Complete and submit the Data safety form after the SDK/provider audit.
- [ ] Complete the Background Location Permissions Declaration and upload the demonstration video.
- [ ] Grant internal tester access and validate the Play-installed build.
- [ ] Complete Play review; no submission or review is claimed complete.
- [ ] Keep Android Auto template changes blocked until validation on the Play-installed build in a real motorcycle vehicle.
- [ ] Keep the iOS CI workflow proposal-only; CarPlay remains deferred.

## Implemented Code Evidence (Tasks 1-7 Of This Sequence)

| Task | Evidence | Status |
|---|---|---|
| 1: backend deletion invariant | Publish commit `6ba114cf7b5cbdb49c8a61fcf02add8a3b180944`; focused + full Edge suite passing | Implemented, tested, and deployed to production (function v15). |
| 2: Flutter Account screen | Publish commit `c07af9b75703538478f78691e4d790b8b2db710c`; 55/55 focused tests passing, analyze clean | Implemented and tested. |
| 3: website deletion shell | Publish commit `ccb26faef8a607b9b1e6745b8a9cfb46368f4f26`; site contract 12/12 passing | Implemented and tested. |
| 4: deletion state machine | Publish commit `ae37dd8f5efd4703bb5a49ce27a79f5bb3e8e07e`; controller/site tests 25/25 passing | Implemented and tested. |
| 5: browser auth wiring | Publish commit `1d6c888f37b70c4e4c0a457bef30be1875524df2`; website suite 34/34 passing | Implemented and tested. |
| Review-fix: auth error handling | Publish commit `a7595666629c1fcb99c658e99477536f21271bc3`; website suite 39/39, Flutter 55/55 passing | Implemented and tested. |
| 6: Supabase/Netlify configuration | Redirect allow-list updated; migration applied; Edge Function deployed (v14→v15); protected draft `account-delete-preview` validated end-to-end | Implemented, deployed, and manually verified. |
