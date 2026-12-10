# Android Auto Direct Create and Join Design

**Date:** 2026-12-02
**Status:** Approved implementation design
**Roadmap:** RG-005 / RG-006
**Sequencing:** Plan amendment 3 permits implementation before RG-003/RG-004 device evidence; those remain completion and release gates.

## Goal

Allow a rider to create or join a RideGether ride from Android Auto after required phone permissions and account setup are complete. Preserve Dart as the authority for authentication, validation, operation persistence, and ride mutation. Keep the existing phone-prepared handoff flow available and unchanged.

## Interaction

### Create

1. The car flow root offers **Create ride** and **Join ride**.
2. Create opens an AndroidX `SearchTemplate` for a destination. It does not show the keyboard by default and submits searches only after the host reports submission; the host controls text/voice input behavior while driving.
3. Search uses the existing `RideApi.searchPlaces` and `getPlaceDetails` calls. Show at most five results, plus up to five recent destinations for the authenticated user.
4. The origin is a fresh device location. Check existing foreground/background grants and location-service state first. Car code must never request permissions or open phone-only UI.
5. Preview routes through `RideApi.previewRouteOptions`, using the existing `TWO_WHEELER` default. Show a short route summary and require explicit route selection.
6. Validate the selected route again through `CarPreparedOperationController`, create a normal durable handoff, and return to the canonical flow root. The rider confirms or cancels there. Create still enters Waiting Room; Start remains a separate leader action.

### Join

1. Join opens an AndroidX `SearchTemplate` for the ride code, with keyboard not shown by default.
2. Normalize input to uppercase alphanumeric and require exactly eight characters before any network call.
3. Preview the ride through `RideApi.previewRide`; show only the safe waiting/active summary and require explicit confirmation on the canonical flow root.
4. Use the existing prepared-operation controller for revalidation, persistence, idempotent execution, and recovery. A waiting ride enters Waiting Room; an active ride opens existing navigation.

### Recent destinations

Keep at most five destination place IDs and display names per authenticated user in app-private storage. Re-fetch place details and recompute the route from the current origin when a recent destination is selected. Do not store current coordinates, route polylines, ride codes, or recent-join history. Clear the recent list when the authenticated user changes.

## Runtime and trust boundaries

- Add typed, protocol-versioned car search/selection operations. Keep read-only search queries distinct from Create/Join mutation commands.
- Return only bounded display summaries and opaque selection IDs to Kotlin. Keep Places session tokens, full route candidates, coordinates, display-name execution payloads, and prepared drafts in Dart-owned memory/persistence.
- The native layer returns a selected opaque ID; Dart resolves it against the current search/result set, rejecting stale IDs.
- Create/Join execution continues through `CarPreparedOperationController` and the existing server operation journal. No new backend action or migration is needed.
- Derive the ride display name from the current account profile when available. If absent, collect a short name using a separate host-controlled `SearchTemplate`; cap it at 32 characters and do not echo it into snapshots or logs.
- Use stable UUIDs and the current operation-recovery behavior for confirmation and retry. Never create a new operation UUID to retry an unresolved mutation.

## Input and driving constraints

- Use AndroidX `SearchTemplate`; set `showKeyboardByDefault` to false. Let the host enforce parked/driving restrictions and supply its supported voice input.
- Do not query on each text change. Enforce a 100-character destination query limit, 32-character display-name limit, and 8-character normalized ride-code limit.
- Keep result lists within the host content limit; show at most five rows.
- Do not request permissions, show disclosures, open a browser, or launch an Activity from a car screen.
- Keep the non-active screen stack bounded. Search and route-choice screens must return to the canonical flow root before confirmation or navigation.

## Failure behavior

- Missing location permission, disabled location service, unavailable display name, or incomplete phone setup shows **Complete setup on phone** without triggering a phone UI.
- Empty/invalid search, no results, stale selection IDs, invalid/ended ride codes, route errors, and API failures render short safe messages with retry/back options.
- Process death, auth change, expiry, and retryable server failures retain existing prepared-operation semantics.
- A newer search invalidates old selection IDs; a second Create/Join cannot race or replace a prepared execution silently.

## Verification

- Dart tests for strict input validation, user-scoped recent destinations, stale selection rejection, no-prompt location behavior, route preview/selection, Join preview, and prepared-operation handoff.
- Native JVM tests for search result list limits, loading/error/empty states, selection navigation, stable operation IDs, and bounded stack behavior.
- Flutter channel/contract tests for protocol versioning, typed request/response shapes, malformed payloads, sensitive-material rejection, and no display-name/query leakage into snapshots.
- Focused Flutter and Android tests plus static analysis are required before pushing.
- DHU parked/driving behavior, two-rider flows, recovery, and real-device permission behavior remain deferred to the other laptop. RG-003/RG-004 must not be marked DONE until their original evidence gates pass.

## Out of scope

- Changing the phone-prepared Create/Join flow or active navigation template.
- New backend actions, database migrations, production Supabase changes, app-version changes, Play uploads, or release publication.
- Persisting ride codes or join history.
- Car-side account linking, password entry, or app permission requests.
- Changing route mode defaults, group ride authority, or Start/End semantics.
