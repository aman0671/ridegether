# Phase 18 — Privacy and retention

Status: **Policy documented; destructive cleanup intentionally not implemented**

## Current behavior

| Data | Collection/access | Current deletion behavior |
|---|---|---|
| Live GPS | Starts only for an active ride after location permission and the navigation/group lifecycle starts. Visible only to authenticated active ride members through the private ride topic and latest-location state. | Publishing stops when the lifecycle stops, the rider leaves, the ride ends, membership is revoked, or the app tears down. A rider's latest location is deleted on leave; all latest locations are deleted when the ride ends. An abnormally abandoned ride can retain its last snapshot until explicitly ended. |
| Chat | Active ride members only; sender identity is server-derived. Riders who leave and rejoin the same active ride regain the history. | All chat events are deleted when the ride ends. An active ride that is never ended retains them. |
| SOS | Active ride members only. Includes the captured emergency location when available. | SOS records and acknowledgements are currently preserved after ride end; ride access is removed, so clients cannot continue reading the ride through normal APIs. No automatic retention limit exists. |
| Avatar | Private object; owner plus members of a shared non-ended ride can read it. | Persists until replaced or removed. Shared access ends with the ride or membership. No account-deletion cleanup is implemented. |
| Membership/ride metadata | Required for membership, authorization, route, and lifecycle state. | Member rows and ended ride records remain; `left_at`/`ended_at` record closure. |

## Proposed production retention

- Delete any orphaned latest-location snapshots no later than 24 hours after their ride's last activity; keep immediate leave/end deletion.
- Keep chat deletion at ride end, with a seven-day fail-safe for rides that were never formally ended.
- Retain SOS records for 30 days after ride end, then delete the SOS, acknowledgement, and precise-location fields. Confirm this period in the privacy policy before implementation.
- Keep an avatar while the account exists; delete it immediately when the user removes it and within 30 days of an account-deletion request.
- Retain basic ended-ride metadata for 30 days, then delete or irreversibly anonymize it unless a defined legal/security need requires longer.
- Provide a self-service account-deletion request before Play production release. Revoke access immediately and complete deletion of avatar and personal/member data within 30 days.

No cleanup job or destructive migration was added in this phase. The owner must approve the periods and account-deletion behavior first.
