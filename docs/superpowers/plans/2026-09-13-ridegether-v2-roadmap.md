# RideGether V2 Implementation Roadmap

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver RideGether V2 as a Flutter Android+iOS group-navigation app using a leader-owned canonical Google route, private live rider state, safety events, and web-to-app ride links.

**Architecture:** Work is split into four independently testable vertical stages so each stage can be reviewed and rejected without destabilizing later work. The current Supabase backend is evolved in place, while the existing Netlify site remains operational until the native flow is ready.

**Tech Stack:** Flutter 3.44+, Dart 3.12+, Google Navigation for Flutter, Supabase Auth/Postgres/Edge Functions/Realtime, Google Places API (New), Google Routes API, Netlify.

**Spec:** `docs/superpowers/specs/2026-09-13-ridegether-v2-design.md`

## Global Constraints

- Android API 24+ and iOS 16.0+.
- One leader-owned canonical route per active route version.
- Active late joining is supported.
- High-frequency GPS state is ephemeral.
- Only ride members may receive private live state.
- Regroup and SOS are explicit actions.
- Only the leader changes group route or ends ride.
- Existing web MVP stays usable during native migration.

---

- [ ] **Stage 1 — Mobile Foundation and Canonical Route Selection**  
  Plan: `2026-09-13-ridegether-v2-stage-1-foundation.md`  
  Exit: Android+iOS can auth, create/join, search places, choose/store one canonical route, enter waiting room, start, and route active late joiners to live-screen placeholder.

- [ ] **Stage 2 — Embedded Navigation, Late Join, Route Rejoin**  
  Plan: `2026-09-13-ridegether-v2-stage-2-navigation.md`  
  Exit: both platforms run turn-by-turn navigation from canonical route token and recover off-route riders through a forward rejoin point.

- [ ] **Stage 3 — Private Realtime and Safety**  
  Plan: `2026-09-13-ridegether-v2-stage-3-realtime-safety.md`  
  Exit: private live markers, stale/reconnect states, left-behind warnings, Regroup, and SOS work without permanent GPS history.

- [ ] **Stage 4 — Route Change, Deep Links, Release**  
  Plan: `2026-09-13-ridegether-v2-stage-4-route-change-deeplinks-release.md`  
  Exit: leader active-route changes propagate/recover, web links open the app, security/privacy hardening is enabled, and road-test acceptance passes.

## Execution Order

Do not start a later stage until the previous stage's exit criteria pass on both Android and iPhone. Stage 1 is the immediate next implementation target.
