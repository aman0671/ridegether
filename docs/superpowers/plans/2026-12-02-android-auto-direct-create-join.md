# Android Auto Direct Create and Join Implementation Plan

**Roadmap:** RG-005 / RG-006
**Design:** `docs/superpowers/specs/2026-12-02-android-auto-direct-create-join-design.md`
**Execution:** Approved by the user on 2026-12-02; physical DHU evidence is deferred under plan amendment 3.

## Constraints

- Preserve the existing phone-prepared handoff and active navigation behavior.
- Keep auth, full operation payloads, and authoritative ride state in Dart.
- Reuse existing Places, route-preview, ride-preview, prepared-operation, and operation-journal APIs. No backend migration is planned.
- Never request permissions, open an Activity, or log search/name/code/payload values from a car screen.
- Keep recent destinations app-private, user-scoped, bounded to five, and free of precise origin coordinates or join codes.
- Do not deploy, release, or change production configuration. The user authorized pushing this implementation after available checks pass; physical device evidence remains pending.

## Implementation sequence

### 1. Protocol v3 and safe query results

- Add typed commands for destination search, recent destinations, selecting a destination, selecting a route, and Join preview.
- Add bounded response data for search rows and route summaries; do not place query text, display names, ride codes, coordinates, Places session tokens, or route payloads in snapshots.
- Validate protocol version, command payload shape, maximum lengths, and opaque IDs on both Dart and Kotlin sides.
- Preserve stable operation IDs and current behavior for prepared confirm/cancel/recovery/start.
- Add Dart contract/channel tests and Kotlin bridge tests; run them before UI work.

### 2. Dart direct-operation orchestration

- Add a `CarDirectOperationController` that owns Places session tokens, current suggestion/route selections, recent-destination storage, and the per-user in-progress input state.
- Search only on submission; return at most five labels with opaque IDs. A newer query invalidates prior suggestion IDs.
- Resolve Place Details and current location in Dart. Check existing location grants and service state without requesting permission; fail with `phone_setup_required` when unavailable.
- Preview candidate routes, retain complete candidates only in Dart, and return short summaries plus opaque selection IDs.
- For a selected route, validate through `CarPreparedOperationController`, persist the normal handoff, and let the existing confirmation flow execute it.
- For Join, normalize and validate the eight-character code, preview it, then create the same normal prepared handoff.
- Recompute a recent destination route from the current origin; clear in-progress selections and recents on user change.
- Add unit tests for limits, session isolation, stale IDs, permissions, route preparation, Join preview, recents, and failure recovery.

### 3. Native car screens

- Replace the phone-instruction-only Create/Join actions with SearchTemplate-based flows.
- Use no default keyboard, submitted-only queries, bounded result lists, clear loading/empty/error states, and a distinct confirmation before any ride mutation.
- Collect a short display name only when account metadata has none; validate it and keep it out of snapshots/logs.
- Return search/route screens to the canonical flow root before prepared confirmation; keep the stack bounded and preserve active navigation routing.
- Add pure JVM tests for input normalization, presenters, row limits, action visibility, and stable command IDs.

### 4. Focused validation and delivery

- Run focused Flutter contract/channel/direct-operation tests and affected coordinator/runtime tests.
- Run focused Android bridge/screen/session tests, Kotlin compilation, and Android lint if available.
- Run formatting, analysis, and `git diff --check`; review that only the scoped implementation/docs/tests changed.
- Push the implementation branch after the available checks pass, and report exact commit and any environment-blocked checks.
- Leave two-rider message/SOS, parked/driving SearchTemplate behavior, real-location permission behavior, process recovery on device, and vehicle validation pending for the other laptop. Do not mark RG-003/RG-004 complete.
