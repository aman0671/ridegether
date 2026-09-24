# Phase 14 — SOS security

Status: **Complete; live-device retest deferred by owner**

## Security verification

- SOS creation, acknowledgement, and resolution require an authenticated active ride member.
- The backend derives the acting member from authentication and ride membership; clients cannot choose another sender identity.
- Duplicate SOS requests are idempotent.
- A rider cannot acknowledge their own SOS.
- Only the SOS sender or ride leader can resolve the event.
- SOS coordinates are validated.
- SOS creation is intentionally excluded from rate limiting, so an emergency request is not silently suppressed.
- Route summaries used to show responder-to-SOS distance remain server generated.

## Resolve behavior

The resolve option already exists. The SOS sender sees **Cancel SOS** and the ride leader sees **Resolve**. Resolving removes the active SOS presentation and stops the urgent alarm once no unresolved SOS remains.

## Crash found and fixed

On a real Android device, tapping **View rider** crashed inside the Google Navigation Android Auto plugin with `No valid android auto view found`. The phone attempted to animate the Android Auto camera even though the car map surface was detached.

`AndroidAutoRideProjection.focusRider` now returns immediately while detached and tolerates the host removing its map during the availability transition. Regression tests cover both detached and attached behavior.

## Verification evidence

- Deno SOS contract tests: 20 passed, 0 failed.
- Android `RideAlertReducerTest`: passed.
- Flutter phone SOS resolve/cancel regression: passed with no Flutter exception.
- Flutter Android Auto projection tests: detached focus sends no camera update; attached focus sends one update.

The owner asked to consider the current startup/View Rider issue fixed for now. A final real-device View Rider + Resolve retest remains a release-regression item; it is not represented as completed here.
