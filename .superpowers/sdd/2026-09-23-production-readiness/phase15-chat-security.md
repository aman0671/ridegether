# Phase 15 — Chat security

Status: **Complete**

## Verified controls

- `create_event` requires an authenticated member of the target ride and requires that ride to be active.
- The backend supplies `member_id` and `senderName` from authenticated membership. Client-supplied sender identity is ignored.
- A message must contain exactly one allowlisted preset or one non-empty custom string.
- Custom text is limited to 120 Unicode code points and rejects control characters.
- Chat is rate-limited to 20 messages per user, ride, and minute.
- A member of Ride A cannot write a message into Ride B.
- Events reach clients through the ride's private Realtime topic.

## Verification

Added focused contract checks for cross-ride injection, inactive rides, and forged sender names. The full handler suite passes when run with the documented read permission.
