# Phase 21 — Google Play compliance preparation

Status: **Tasks 1-7 code/site sources are implemented and locally tested. Play Console and production operator gates remain pending.** The operator-facing worksheet is [docs/play-console-1.0.0+21-compliance-worksheet.md](../../../docs/play-console-1.0.0+21-compliance-worksheet.md).

## Implemented Behavior Evidence

| Area | Proven behavior | Evidence/status |
|---|---|---|
| Guest identity | Google/email linking, stable guest UUID behavior, active-ride conflict protection, and local deletion sign-out | Task 3 publish commit; 13 focused tests and scoped analysis pass. Supabase provider configuration remains pending. |
| Account prompt | One dismissible home-only prompt; 14-day suppression; no ride-flow prompts | Task 4 publish commit; 21 account/ride/app smoke tests and scoped analysis pass. |
| Account deletion | Exact `delete_account`/`endLedRides` contract; leader/rider confirmations; pending retry; sign-out/cache clear only after `complete` | Task 5 publish commit; 75 account/API/ride-flow/app-smoke tests and scoped analysis pass. Live test-account deletion remains pending. |
| Background location | Foreground first; status check; approved disclosure before background request; cancellation/denial stops navigation and publishing | Task 6 publish commit; 65 navigation/phone-alert tests and scoped analysis pass. Play-installed/device verification remains pending. |
| Public policy pages | Local privacy, deletion request, and non-terminal confirmation pages; static Netlify form and captured query-share root | Task 7 publish commit; site contract 8/8 and offline Netlify build pass. Production deploy/form registration remain pending. |

## Data Safety Audit Inputs

These facts are implementation evidence, not submitted Play Console answers. Complete the field-by-field SDK/provider audit in [the compliance worksheet](../../../docs/play-console-1.0.0+21-compliance-worksheet.md) before selecting Data Safety responses.

- Precise foreground/background location supports navigation, live rider positions, route progress, and safety updates during an active ride. Background access is requested only after the in-app disclosure and is not used for advertising.
- Anonymous user IDs are created automatically. Email linking is optional. Display names identify ride members; profile photos are optional.
- Messages, SOS/events/acknowledgements, route/navigation state, and ride membership support active group rides. Task 1 database tests cover ride-end deletion of locations, routes, events, acknowledgements, and messages.
- Account deletion removes or anonymizes account-linked data and owned storage after backend preparation and identity cleanup. A `pending` result retains a restricted cleanup row with identifier/retry metadata until cleanup completes; the app does not claim completion while pending.
- Traffic is HTTPS-only and Android cleartext traffic is disabled. Encryption-at-rest claims and bundled SDK diagnostics/telemetry must be verified against provider/SDK documentation before the form is submitted.
- No advertising use is present in the implemented flows. Recheck the final bundled SDK inventory before answering the Play form.

## Background Location Declaration And Video

**Declared core feature:** active-ride live location and safety updates.

Background location lets group members continue receiving live rider positions, route progress, and safety updates while a user-started active ride continues with the app not visible. Foreground permission is handled first. If background access is still needed, the app shows the approved disclosure before Android’s runtime prompt. Not now, system-back, or denial stops navigation/location publishing; retry begins only from a later deliberate navigation action.

Approved disclosure:

> RideGether collects location data to provide live rider positions, route progress, and ride safety alerts during an active ride, even when the app is closed or not in use. Your location is shared only with riders in the same active ride and is not used for advertising.

The video target is **30 seconds maximum**. The shot list is: open RideGether; follow the normal path to the full disclosure; tap Continue; show the Android runtime permission prompt; grant it and show a live ride with RideGether backgrounded; if the active Play form asks for decline evidence, show Not now/system-back and a later deliberate retry. No video has been recorded or uploaded.

## Pending Operator Gates

- [ ] Set the site’s runtime configuration in Netlify’s environment, without placing values in source control.
- [ ] Review/deploy the site to a Netlify preview; verify root/query-share behavior, `/privacy`, `/delete-account`, form POST, and `/delete-requested`. No production deploy has happened.
- [ ] Deploy the accepted site to production and verify both public URLs and Netlify Forms registration.
- [ ] Enter `https://ridegether.netlify.app/privacy` in the Play Console privacy-policy field.
- [ ] Enter `https://ridegether.netlify.app/delete-account` in the separate account-deletion URL field.
- [ ] Complete the SDK/provider Data Safety audit and submit the Data Safety form.
- [ ] Complete the Background Location Permissions Declaration and upload the short video.
- [ ] Grant internal tester access, upload/test the approved Play build, and complete Play review.
- [ ] Keep Android Auto template changes blocked until validation on a Play-installed build in a real motorcycle vehicle.
- [ ] Keep the iOS CI workflow proposal-only and CarPlay deferred.

No production website deploy, Play Console submission, internal rollout, review, or vehicle validation is claimed complete. Official guidance: [Background location requirements](https://support.google.com/googleplay/android-developer/answer/9799150), [prominent disclosure guidance](https://support.google.com/googleplay/android-developer/answer/11150561), and [account deletion requirements](https://support.google.com/googleplay/android-developer/answer/13327111).
