# Play Console 1.0.0+21 Compliance Worksheet

Date prepared: 2026-09-26
Status: Code evidence is documented. Production deployment, Play Console entry/submission, tester access, and Play review are not complete.

## Public URLs And Declared Feature

| Play Console field | Exact value | Evidence/status |
|---|---|---|
| Privacy policy URL | `https://ridegether.netlify.app/privacy` | Local page is implemented in Task 7. Production deployment/content verification is pending. |
| Account deletion URL | `https://ridegether.netlify.app/delete-account` | Local page and static request form are implemented in Task 7. Production deployment/form registration verification is pending. |
| Background location feature | Active-ride live location and safety updates | Task 6 permission order and disclosure are covered by passing tests. Final Play-installed device behavior remains unverified. |
| Background-location video target | 30 seconds maximum target length | Video has not been recorded or uploaded. |

The public site’s root/share behavior remains query based: `/?ride=<CODE>`. `/ride/:code` remains unsupported and returns 404; the local site adds no `/ride/*` rewrite.

## Data Safety Audit Draft

These are implementation facts for the operator’s SDK/code review, not submitted Play Console answers. Verify all bundled SDK behavior and the live production configuration before selecting or submitting answers.

| Category | Collection and purpose | Optionality | Sharing | Security, retention, deletion, and follow-up |
|---|---|---|---|---|
| Precise location | Device location and route progress support navigation, live rider positions, and ride safety during an active ride. Background location permits updates while RideGether is closed or not in use during that ride. | Location permission can be declined. Navigation requiring background access stops on denial, Not now, or system-back dismissal. | Authorized members of the same active ride; Supabase ride services and Google Maps/Navigation services process data needed to provide the feature. | Requests use HTTPS. Ride-end database tests assert location snapshots are deleted. Audit Google SDK collection/retention and production settings before submission. |
| User IDs | A persistent anonymous Supabase user ID is created for guest identity, ride membership, and account operations. | Created for app use; account linking is optional. | Supabase Auth/backend. Ride participants see member-facing profile data, not a promise of public user-ID display. | Account deletion queues identity cleanup; pending rows may temporarily retain the ID until cleanup completes. |
| Email address | Collected only when a guest chooses email linking or an existing-account sign-in link. | Optional; not required to continue as a guest. | Supabase Auth and email delivery provider. Not shown to other riders by this feature. | Account deletion removes the Auth identity after backend preparation and cleanup; verify provider-side mail logs/retention before the Data safety answer. |
| Display name and profile photo | Display name identifies ride members; optional avatar personalizes the ride. | Name is required to create/join a ride; photo is optional. | Display name/photo are visible to authorized participants in the same ride. Supabase Storage processes avatar objects. | Account deletion removes owned avatar objects; ride-end cleanup removes ride-scoped membership/content. Verify provider retention. |
| Messages | User-entered ride messages support group coordination. | Optional user action. | Members of the same ride and the backend/storage services that provide the feature. | Task 1 database tests cover message deletion when a ride ends. No advertising use. |
| SOS and ride events | User-triggered SOS, acknowledgements, and safety events support rider response and coordination. | SOS/events are user initiated; not required for ordinary app use. | Participants in the same active ride and the backend. SOS alerts do not dispatch emergency services. | Task 1 tests cover deletion of ride events/acknowledgements and route-summary cache on ride end. No automatic emergency-service calling. |
| Route and navigation state | Origin/destination, travel mode, selected route, ride status, and route progress support navigation and group coordination. | A route is needed for navigation; navigation can be declined while other app features remain available. | Ride participants receive ride-relevant state; Google Maps Platform and Supabase process requests needed to provide maps/navigation. | Ride-end cleanup deletes routes and ride-scoped records in the tested database path. Verify Google SDK processing/retention separately. |
| Diagnostics and security signals | Navigation crash-stage details are stored/read through the native diagnostics channel for local troubleshooting. Play Integrity tokens support protected create operations; backend security logs record safe error classes. | Diagnostics/Integrity behavior depends on platform and protected operation; inspect release SDK behavior. | Local diagnostic display; Google Play Integrity and backend processing where enabled. Do not claim no SDK telemetry until the SDK audit is complete. | No client transmission of the previous native crash trace was found in the inspected flow. Verify Google Navigation/Maps/Integrity SDK collection and retention. |
| Purpose limitation | Core purposes are account/ride operation, navigation, active-ride location sharing, rider safety, and abuse prevention. | Data tied to an optional feature is collected when that feature is used; required fields/permissions are identified above. | Same-ride participants and necessary service providers. No advertising or sale of location data. | Confirm Play Console purpose labels align with the current questionnaire; do not claim advertising use. |
| Sharing | Active-ride information is shared only with authorized participants in that active ride and necessary service providers. | Applies when a rider joins/uses an active ride. | Supabase, Google Maps Platform, and Netlify process data for their respective app/site functions; ride information is participant-scoped. | Verify current provider SDK disclosures and production access policies before submission. |
| Encryption | App/backend requests use HTTPS; Android cleartext traffic is disabled. | Applies to networked app functions. | Service-provider transport and storage controls also apply. | In-transit encryption is supported by the app’s HTTPS-only configuration. Verify encryption at rest and each provider/SDK’s security controls; do not infer this solely from app code. |
| Deletion and retention | Ride-end cleanup removes ride-scoped locations, routes, events, acknowledgements, and messages covered by the backend tests. Account deletion removes/anonymizes account-linked data and owned avatar storage after the deletion operation completes. | User may request account deletion in Account settings or initiate a web request. | The web form is a manual support request; it does not directly delete an unauthenticated account. Ownership verification occurs before fulfillment. | API may return `pending`; the app stays on Account with retry and does not claim success. On `complete`, client clears avatar/session state and signs out. Production flow remains untested. |
| Temporary cleanup records | Private cleanup queue stores user ID, avatar path, linked-account deletion flag, source ride ID, request time, attempt count, and a safe error class to retry Auth/Storage removal. | Created only when ride/account cleanup requires asynchronous identity cleanup. | Service-role-only backend cleanup worker; not exposed to riders. | Queue row is removed after cleanup completes. It can temporarily contain a personal identifier while retries are pending; disclose this limited retention accurately. |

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

## Operator Checklist: All Pending

- [ ] Deploy the reviewed static site to a Netlify preview and verify root/query-share, `/privacy`, `/delete-account`, form POST, and `/delete-requested`; do not deploy to production until the preview is accepted.
- [ ] Configure the Netlify build environment variables required by `ridegether_site/netlify.toml` without adding their values to the repository; verify the preview app’s create/join/maps functionality.
- [ ] Deploy the approved site to production after the separate preview approval; verify both public URLs and Netlify Forms registration.
- [ ] Enter the privacy-policy URL in Play Console.
- [ ] Enter the account-deletion URL in Play Console as a separate item.
- [ ] Complete and submit the Data safety form after the SDK/provider audit.
- [ ] Complete the Background Location Permissions Declaration and upload the demonstration video.
- [ ] Grant internal tester access and validate the Play-installed build.
- [ ] Complete Play review; no submission or review is claimed complete.
- [ ] Keep Android Auto template changes blocked until validation on the Play-installed build in a real motorcycle vehicle.
- [ ] Keep the iOS CI workflow proposal-only; CarPlay remains deferred.

## Implemented Code Evidence (Tasks 1-7)

| Task | Evidence | Status |
|---|---|---|
| 1: database cleanup | Publish `c8b1b209db243d3026a149a25c0904103bc9ebd2`; clean-stack pgTAP 57/57, Node contract 5/5 | Implemented and tested; deployment/console actions remain separate. |
| 2: Edge cleanup consumer | Publish `66fc697529d139079011e3ebc623d9c0bbb97043`; deletion pgTAP 43/43, RLS pgTAP 19/19, Edge tests 129/129, `deno check` exit 0 | Implemented and tested; production deployment not claimed. |
| 3: account linking | Publish `80042ae0c9c1413859f8da564f07991a7b809185`; focused tests 13/13 and scoped analysis clean | Implemented and tested; provider dashboard setup remains pending. |
| 4: restrained account prompt | Publish `73042fa7c1f8ea976664d8848a5d6cc5a9492a56`; regression tests 21/21 and scoped analysis clean | Implemented and tested; no prompt appears in ride flows. |
| 5: account/deletion UI | Publish `a17593755d02322ebb04d4b04307b6931306a6f8`; account/API/ride tests 75/75 and scoped analysis clean | Local code implemented and tested; live browser/deletion checks remain pending. |
| 6: background disclosure | Publish `88f1427447c129f27284e21f9d1e9f8f4aac1ae5`; navigation/phone-alert tests 65/65 and scoped analysis clean | Implemented and tested; Play-installed video/device validation remains pending. |
| 7: privacy/deletion site | Publish `7931347233dc00516761dd78d35658f605424c6e`; contract 8/8 and offline Netlify build complete | Local site implemented; no Netlify deploy or production form verification. |
