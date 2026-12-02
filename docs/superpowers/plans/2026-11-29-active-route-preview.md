# Active Route Preview Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Start RG-014 with a version-bound route preview for the leader of an active ride.

**Architecture:** Add a read-only `ride-api-v2` action. Use existing ride authorization, Places details, Routes candidates, and route-option rate limits. Preview has no permission to change the ride.

**Tech Stack:** Deno, `ride-api-v2`, Google Places/Routes through existing adapters

**Spec:** `docs/superpowers/specs/2026-11-29-shared-route-editing-design.md`

## Global Constraints

- Work in the existing local feature workspace. Use test doubles for external provider calls.
- Leave the current phone and Android Auto ride flows intact. Apply route changes in a later transactional slice.

## Review Focus

- An outdated version, unauthorized caller, missing current location, or incomplete destination selection must fail before a provider call.
- A successful preview must leave the active version and destination untouched.

### Task 1: Preview an active route

**Files:**
- Modify: `ridegether_v2/supabase/functions/ride-api-v2/handler.ts` (publish clone)
- Test: `ridegether_v2/supabase/functions/ride-api-v2/ride_api_contract_test.ts` (publish clone)

**Interfaces:**
- Accept `active_route_options` with `rideId`, `expectedRouteVersion`, `originLat`, `originLng`, and optional `destinationPlaceId`/`destinationSessionToken` together.
- Return `baseRouteVersion`, `origin`, `destination`, and `candidates`. The existing destination is used when the optional pair is absent.

- [x] Add handler contract tests for current and replacement destinations, invalid location/fields, stale route version, non-leader, waiting ride, rate limiting, and no ride mutation. Run the `active_route_options` tests and observe the missing action.
- [x] Implement the action through the existing adapters and rate limit. Run the focused tests, full Edge suite, Deno format and lint, and `git diff --check`.
- [x] Record the evidence without a commit. Keep the full RG-014 gate open for transactional replacement and isolated integration.

### Task 2: Apply a route version atomically

**Files:**
- Create: `ridegether_v2/supabase/migrations/20261129152443_active_route_replacement.sql` (publish clone).
- Test: `ridegether_v2/supabase/tests/active_route_replacement.sql` (publish clone).

**Interfaces:**
- `public.ride_api_v2_replace_active_route(uuid, uuid, integer, uuid, text, jsonb)` accepts the ride, authenticated actor, expected version, operation UUID, trusted request hash, and a server-resolved candidate and destination. Only `service_role` can execute it.
- The current leader and membership must still hold at write time. Under the ride row lock, exact replay returns the original route, conflicting replay fails, and a new operation requires the expected version to be current. A single transaction inserts an immutable route version and updates the ride pointer and destination. The original ride origin stays intact.
- The next Edge slice must bind confirmation to a server-issued preview and derive the request hash itself before calling this RPC. The preview endpoint stays read-only until that slice lands.

- [x] Write pgTAP coverage and observe RED on the missing RPC.
- [x] Implement the restricted RPC and run the test with the migration inside a rolled-back transaction on the local isolated stack.
- [x] Record the tested database leg and keep RG-014 open for trusted confirmation, app recovery, and integration.

## Evidence

- 2026-11-29: Both preview tests failed on the missing action first, then passed. Full Edge suite: 143 passed. Deno formatting, lint, and Git whitespace checks passed.
- 2026-11-29: PostgreSQL reported the replacement function missing on RED. With the migration loaded, 14/14 pgTAP assertions passed. The fixture, temporary pgTAP extension, and migration rolled back afterward. The local Realtime trigger warned that its messages partition was unavailable during fixture updates, so this run supplies SQL evidence only. Concurrent requests in separate sessions and app-to-app propagation remain open.
