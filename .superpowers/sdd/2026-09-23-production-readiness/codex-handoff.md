# Codex handoff — RideGether production hardening (continued from Claude session)

## Start here

Forward roadmap after Phase 20:
`docs/superpowers/plans/2026-09-24-android-release-ios-roadmap.md`. It separates
the remaining Play Console gates, iOS phone delivery, and the later
Apple-entitlement-dependent CarPlay work. Follow it without repeating completed
phases.

- Worktree: `C:\Users\<local-user>\Downloads\RideGether_V2_Planning_Pack\.worktrees\live-rider-markers`
- Branch: `feat/live-rider-markers`
- Flutter app directory: `ridegether_v2`
- Android package: `app.ridegether.mobile`
- Supabase project ref: `gzwvfaopdrkhfjopblnu`
- Deployed backend function: `ride-api-v2`, currently **version 14** (only function deployed — `ride-api` v1 has been fully undeployed and its local source removed)
- Working tree is still intentionally dirty with substantial uncommitted work from this and prior sessions — do not reset/clean/checkout over it.

## Machine-specific tooling notes (read before touching Supabase)

- `supabase db push` / `db push --dry-run` **hang indefinitely** on this machine (blocked direct Postgres TCP, corporate network). Never use it. All migrations this session were applied via **Supabase Dashboard → SQL Editor**, pasting the exact migration file contents.
- **Mandatory rollout order** learned the hard way (caused one live outage): apply the DB migration first, verify it live, and only then deploy dependent Edge Function code. Never deploy code that depends on a migration before confirming the migration actually succeeded.
- `supabase functions deploy <name> --project-ref gzwvfaopdrkhfjopblnu --use-api` and `supabase functions list` / `supabase functions delete` all work fine via the CLI (HTTPS management API) — only `db push` is blocked.
- Node.js on this machine is a portable install (no admin rights): prepend `$env:USERPROFILE\tools\node-v24.19.0-win-x64` to PATH; Deno is at `$env:USERPROFILE\.deno\bin`.
- PostgREST's schema cache can silently not know about a table that was **never actually applied** (not just stale) — a `PGRST205 "Could not find the table ... in the schema cache"` error on one action while other actions work fine is the tell. Don't assume this means your newest change is broken; check whether the table it's complaining about was ever actually migrated.

## What's been completed (all live in production unless noted)

| Phase | Status | Summary |
|---|---|---|
| 1 — Production audit | ✅ Complete | Found + fixed CRITICAL debug-signed release build |
| Release signing | ✅ Live | Real upload keystore, SHA-1 `E9:3A:4D:BF:5E:E8:BD:45:B3:FD:A3:37:2E:3E:BD:00:F5:89:B9:CD` |
| R8/minification | ✅ Live | `isMinifyEnabled`/`isShrinkResources` on, verified no broad keep rules needed |
| 2 — Backend authorization | ✅ Complete (audit only) | Existing `ride-api-v2` design already passed every check — no code changes needed |
| 3 — Legacy `ride-api` v1 cleanup | ✅ Complete | Undeployed live, local source deleted, zero references remain anywhere |
| 4 — Rate limiting / cost abuse | ✅ Live | Atomic Postgres rate limiter + SOS route-summary cache, live 429 smoke-tested |
| 5 — Live-location cost optimization | ✅ Live, verified on 2 real phones | `member_joined`/`member_left` Realtime + active-ride poll 5s→20s |
| 6 — Play Integrity | 🟡 Code complete, Play validation pending | Full reusable plumbing built; blocked on Play Console existing |
| 7 — Entitlement system | ✅ Live | `user_entitlements` table + `entitlement_state` action, read-only, no trial activation exposed |
| 8 — Reinstall trial protection | 🟡 Designed, Play-Console blocked | Recommends Device Recall; explicitly not implemented yet |
| 9 — Multi-account abuse | ⏸ Deferred | Depends on same Play/device signals as Phase 8 |

### Phase 1 — Production audit
PASS/WARN/FAIL across signing, secrets, debug leftovers, network, permissions. Confirmed clean: no secrets anywhere in tracked files or git history (`AIzaSy`, private keys, service-role key, JWTs all searched, 0 hits). Medium/low findings (raw Navigation SDK diagnostics shown to users, unstripped `debugPrint`) were noted but not treated as blockers.

### Release signing + R8
`android/app/build.gradle.kts` now loads `android/key.properties` (git-ignored) and signs release with a real upload key instead of the Flutter debug key. **Gotcha already hit and fixed once**: after switching signing keys, Maps/Navigation went blank on a real device with zero logcat errors — root cause was the Google Cloud Android API key's SHA-1 restriction still pointing at the old debug key. Fixed by adding the new SHA-1 to the Cloud Console key restriction. **Remember this pattern if the signing key ever changes again.**

### Phase 4 — Rate limiting
`supabase/migrations/20260923020000_rate_limiting.sql`: `private.rate_limit_counters` + `public.rate_limit_check` (atomic fixed-window, security-definer, service_role-only). Applied to `create` (5/hr), `preview`+`join` shared bucket (10/min + 60/min per-IP secondary), `state` (30/min), `location` (30/min), `route_options` (6/min + 30/hr), `select_route` (10/min), chat (2s cooldown + 20/min), `acknowledge_event`/`resolve_event` (20/min), `place_search` (15/10s + 60/min), `place_details` (5/10s + 30/min). SOS is explicitly **never** rate-limited (idempotency/dedup only). `entitlement_state` later added at 10/min. HTTP 429 + `Retry-After` header. SOS route-summary caching (`private.sos_route_summary_cache`, 15s TTL per event+responder) avoids re-billing Google Routes on rapid polling.

### Phase 5 — Live-location cost optimization
`supabase/migrations/20260923030000_membership_realtime.sql`: trigger on `public.ride_members` broadcasts `member_joined`/`member_left` on the existing private `ride:<id>:live` Realtime topic (no new RLS policy needed — reuses the existing topic-scoped policy). Flutter listens and triggers an immediate `sessionController.refresh()` rather than duplicating membership logic client-side. Active-ride `state` poll changed from 5s → 20s (waiting-room stays 3s; location HTTP persistence stays 12s; Realtime location broadcast stays 2.5s; chat/SOS unchanged, already event-driven via existing triggers). **Verified live on two real Android phones**: join/leave/chat/SOS all propagate, latency "several seconds up to ~20s" (owner accepted this for the release).

**Important bug found and fixed during this phase** (not actually caused by Phase 5): `public.ride_event_acknowledgements` (from an old migration, `20260921000000_sos_acknowledgements.sql`) had **never been applied to production** at all, causing `join`/`state` to fail with `PGRST205`/`server_error`. Fixed by re-running that migration's exact (idempotent) SQL via the Dashboard. If you ever see a similar "table not found in schema cache" error, check whether the table was ever actually migrated before assuming it's a cache staleness issue.

### Phase 6 — Play Integrity (code complete, not yet validated)
Reusable, operation-agnostic Play Integrity Standard API plumbing (`com.google.android.play:integrity:1.6.0`):
- Android: `IntegrityBridge.kt` — proper two-stage lifecycle (warm the token provider once, reuse it, drop+re-warm on failure), registered via `app.ridegether.mobile/integrity` MethodChannel in `MainActivity.kt`. Non-secret Cloud Project Number flows through `secrets.properties` → manifestPlaceholder → AndroidManifest meta-data (currently placeholder `0`).
- Flutter: `lib/features/integrity/` — `IntegrityTokenProvider` + `IntegrityRequestSigner` (versioned `ridegether-integrity-v1` canonicalization, SHA-256 via the `crypto` pub package). Wired into `RideApi.createRide` as the temporary proof-point — attaches `{integrityToken, requestHash}` only if available, never blocks.
- Backend: `supabase/functions/ride-api-v2/integrity.ts` — **server independently recomputes the expected hash** from its own JWT-verified data and compares against Google's decoded token; never trusts a client-supplied hash. Verdict reasons distinguished and logged (never the raw token). `INTEGRITY_MODE=observe` (server-controlled env var) — never blocks anything yet.
- **Blocked**: needs a real Cloud Project Number, Play Integrity API enabled/linked, a service account granted via Play Console "Setup → API access", and its JSON key set as Supabase secret `GOOGLE_PLAY_INTEGRITY_SERVICE_ACCOUNT`. None of that exists yet. Do not spend more time on this until Play Console exists.

### Phase 7 — Server-side entitlement system (live)
`supabase/migrations/20260924000000_entitlements.sql`: `public.user_entitlements` (`plan` free|trial|premium, trial_started_at/trial_expires_at/trial_consumed, entitlement_source, entitlement_valid_until, 3 consistency CHECK constraints) with RLS + zero anon/authenticated policies (fail-closed, service_role only) and **only** `entitlement_get_or_create(uuid)` — deliberately **no trial-mutation RPC yet** (owner explicitly deferred `entitlement_start_trial`: unbounded trial-days param + could clobber a premium row; not worth building before Phase 8/9 decides real trial eligibility).

Backend: `entitlement_state` action (10/min rate limit) returns `{effectivePlan, trialConsumed, trialExpiresAt, entitlementValidUntil, serverTime}` — `effectivePlan` is computed server-side and **fails closed** (missing/invalid/`>=`-expired timestamp all report `free`; `NULL` never means "forever"). Flutter: `EntitlementState` + `RideApi.getEntitlementState()` + `EntitlementController` (ChangeNotifier, cache-only, `state` stays null until an explicit `refresh()` — **not wired into app startup**, since there's no consumer feature yet).

Live-verified: fresh anon user → `free`/`trialConsumed:false`; repeated call → same row, no duplicate; normal create/join/state ride flow unaffected.

### Phase 8/9 — Reinstall & multi-account trial abuse (designed, blocked)
**Critical architectural fact**: RideGether uses **Supabase anonymous auth exclusively** — no email/phone/password anywhere. An uninstall+reinstall creates a brand-new, unrelated `auth.users` UUID with no way to recognize "same person." This means `user_entitlements` (keyed by `user_id`) alone cannot prevent trial-reuse across reinstall.

Compared 4 options (Play subscription trial eligibility, Play Integrity Device Recall, optional durable account linking, combinations). **Recommended**: Device Recall as the primary silent signal (reuses Phase 6 plumbing) + optional account linking evaluated later as a separate UX decision — **not implemented**, auth **not changed**. Every real option needs Play Console at minimum; Device Recall additionally needs at least Internal Testing distribution for trustworthy verdicts. Marked `DESIGNED / PLAY-CONSOLE BLOCKED`. Phase 9 deferred for the same reason.

## Test suite status
Last known-good local counts (before Phase 7's rollout, still accurate): **115/115 Deno tests**, **278/278 Flutter tests**, `flutter analyze`/`deno check` clean except one pre-existing unrelated info-lint (`test/rides/live_ui_test.dart` unnecessary import). Run both suites again at the next phase boundary — don't assume they're still green without checking after further changes.

## Complete 26-phase plan — status of every phase

Full original phase text (goals/requirements for every phase, including ones not detailed below) lives in `production-plan.md` in this same folder — treat it as the source of truth for exact wording; this table is the status overlay on top of it.

| Phase | Name | Status |
|---|---|---|
| 1 | Production audit | ✅ Complete |
| 2 | Backend authorization hardening | ✅ Complete (audit-only, no gaps found) |
| 3 | Remove obsolete `ride-api` v1 | ✅ Complete |
| 4 | Cost and abuse protection (rate limiting) | ✅ Live |
| 5 | Live-location cost optimization | ✅ Live, verified on 2 real phones |
| 6 | Google Play Integrity | 🟡 Code complete / Play validation pending |
| 7 | Server-side entitlement system | ✅ Live (read-only foundation, no trial activation) |
| 8 | Reinstall trial protection | 🟡 Designed / Play-Console blocked |
| 9 | Multiple-account trial abuse | ⏸ Deferred (same Play/device-signal dependency as Phase 8) |
| 10 | Google Play Billing foundation | ⏸ Not started — architecture-only phase per plan; still needs Play Console products to fully implement/test, but the *architecture* (purchase token → backend verification → server entitlement, handling pending/renewal/cancellation/expiry/refund/revocation/restore) can be designed once picked up |
| 11 | Ads foundation | ⏸ Not started — design-only until Phase 10/7 entitlement model is stable; AdMob SSV verification required for any rewarded-ad value, per plan |
| 12 | Google Cloud bill protection | ✅ Audit complete / manual console changes pending (`phase12-google-cloud-cost-protection.md`) |
| 13 | Supabase bill protection | ✅ Audit complete / dashboard verification and monitoring pending (`phase13-supabase-cost-protection.md`) |
| 14 | SOS security | ✅ Complete; live-device retest deferred (`phase14-sos-security.md`) |
| 15 | Chat security | ✅ Complete (`phase15-chat-security.md`) |
| 16 | Realtime cross-ride security | ✅ Complete; live policies inspected (`phase16-realtime-security.md`) |
| 17 | Storage/avatar security | ✅ Complete with bounded content-sniffing limitation (`phase17-storage-avatar-security.md`) |
| 18 | Privacy and retention | ✅ Policy documented; cleanup awaits approval (`phase18-privacy-retention.md`) |
| 19 | Security logging | ✅ Live as `ride-api-v2` version 14 (`phase19-security-logging.md`) |
| 20 | Android release hardening (final) | ✅ Complete (`phase20-android-release-hardening.md`) |
| 21 | Play Store compliance prep | ⏸ Deferred by owner; factual draft exists (`phase21-play-store-compliance.md`) |
| 22 | Production AAB | ⏸ Deferred with Play release work; interrupted build is not a release artifact |
| 23 | Google Play Internal Testing | 🚫 Blocked until Play Console account exists — must also finish Phase 5's real two-device UX validation, Phase 6 Integrity verdict validation, and Play App Signing SHA-1 Maps/Navigation re-authorization here |
| 24 | Final regression | 🚫 Blocked until Play-distributed build works (depends on 23) |
| 25 | Store listing | ⏸ Not started — can mostly be prepared before Play Console (name/descriptions/icon/screenshots/support email/privacy-policy URL). Brand: **RideGether — Ride More. Together.** |
| 26 | Production submission | 🚫 Blocked — requires Play Console, Internal Testing pass, Integrity validated, billing/trial tested, compliance complete, regression tests passed. **Never submit automatically — always stop for explicit approval first.** |

## What's next (per owner's explicit direction)

Phase 8/9 are correctly parked until Play Console exists. Continue instead with the **Play-Console-independent** hardening phases, in this order:

1. **Phase 12 — Google Cloud cost protection:** audit complete; no console changes applied. See `phase12-google-cloud-cost-protection.md`. Await owner approval before applying its manual budget/quota checklist.
2. **Phase 13 — Supabase cost safeguards:** audit complete; no dashboard or code changes applied. See `phase13-supabase-cost-protection.md`. Realtime message fan-out is the primary quota risk.
3. Phases 21–26 are deferred by the owner until Play Console/release work resumes. Do not restart them automatically.

Then pause for Play Console registration, after which, in this order: finish Phase 6 (real verdict validation), Phase 8/9 (Device Recall), Phase 10 (Billing architecture + real product/purchase testing), Phase 11 (Ads, production AdMob config), Phase 21 forms (final submission), Phase 23 Internal Testing (also completes Phase 5's two-device test and Phase 6 validation here), Phase 24 final regression, Phase 25 store listing finalization, Phase 26 production submission (never automatic — stop for approval).

**Execution discipline that has been followed throughout and should continue**: one phase at a time, audit/design first with an explicit stop for approval before implementing, exact SQL/code shown before any production deployment, DB migration applied and verified live *before* deploying dependent Edge Function code, minimal token usage (reuse established context, don't rescan the repo), never print secrets.
