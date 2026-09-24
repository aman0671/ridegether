# Phase 16 — Realtime security

Status: **Complete**

## Verified controls

- Both Realtime `SELECT` and `INSERT` policies apply only to `authenticated` users and `broadcast` messages.
- `private.can_access_live_ride_topic` derives access from `auth.uid()`, `ride_access`, the exact `ride:<rideId>:live` topic, and a ride that has not ended.
- A Ride A member therefore cannot subscribe to or publish on Ride B's topic.
- Leaving removes `ride_access`; ending a ride removes all ride access. Both revoke topic access.
- No public or anonymous Realtime policy exists for the ride topic.

## Verification

The existing pgTAP test explicitly covers authorized subscribe/publish, cross-ride subscribe/publish denial, ended-ride denial, and denial after membership removal. A read-only inspection of the live Supabase project confirmed the matching `SELECT`/`INSERT` policies and security-definer access function are deployed.
