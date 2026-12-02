# RideGether Backend Traffic and Scalability Baseline

Date: 2026-11-16

Task: `RG-009`

Environment: isolated local Supabase; production was not contacted

## Scope and method

The VM-only Dart harness in `ridegether_v2/tool/backend_load_harness.dart`
creates disposable confirmed users and exercises the current worktree
`ride-api-v2`, private Realtime channels, exact Create/Join/Start replay,
persisted location snapshots, state polling, RideGether group messages, SOS
acknowledgements, End, and cleanup. It supplies a synthetic selected route, so
no Google API request is made.

Each rider broadcasts every 2.5 seconds, persists location every 12 seconds,
and polls active state every 20 seconds. Private channels are replaced every
five minutes, matching the application behavior. Operation identifiers remain
stable for replay checks.

The harness rejects non-loopback Supabase URLs unless an explicit isolated
remote override is provided. Keys are read only from process environment and
are not written to results.

## Measured results

| Riders | Duration | Peer deliveries | Delivery rate | Location writes | State polls | Reconnects | Delivery p95 | Result |
|---:|---:|---:|---:|---:|---:|---:|---:|---|
| 2 | 30 min | 1,440 / 1,440 | 100% | 300 / 300 | 179 / 180 | pre-reconnect harness | 8 ms | Pass; one state error |
| 5 | 30 min | 14,400 / 14,400 | 100% | 750 / 750 | 450 / 450 | pre-reconnect harness | 18 ms | Pass |
| 7 | 30 min | 30,240 / 30,240 | 100% | 1,043 / 1,050 | 630 / 630 | pre-reconnect harness | 39 ms | Pass; seven location 502s |
| 10 | 30 min | 64,800 / 64,800 | 100% | 1,500 / 1,500 | 900 / 900 | pre-reconnect harness | 40 ms | Pass |
| 15 | 10 min | 50,132 / 50,400 | 99.47% | 748 / 750 | 449 / 450 | 30 / 30 | 71 ms | Pass for bounded run |
| 20 | 10 min | 12,203 / 91,200 | 13.38% | 988 / 1,000 | 585 / 600 | 40 / 40 | 86 ms | Fail |
| 50 | 5 min | 9,858 / 294,000 | 3.35% | 1,179 / 1,250 | 623 / 750 | 50 / 50 | 541 ms | Fail |
| 10 | 2 hr | 257,312 / 259,200 | 99.27% | 5,999 / 6,000 | 3,599 / 3,600 | 240 / 240 | 28 ms | Pass |

The two-hour run crossed the one-hour authentication-token lifetime and
completed with 66 acknowledged-send timeouts, one location HTTP 500, and one
state HTTP 500. Aggregate measured operation failures were approximately
0.18%, under the plan's 1% ceiling. End and cleanup succeeded with no cleanup
failure.

## Traffic reconciliation

Peer-only broadcast fan-out is:

`riders x (riders - 1) x 0.4 x 3600 deliveries/hour`

| Riders | Peer deliveries/hour |
|---:|---:|
| 2 | 2,880 |
| 5 | 28,800 |
| 7 | 60,480 |
| 10 | 129,600 |
| 20 | 547,200 |
| 50 | 3,528,000 |

The measured seven-rider result was exactly 30,240 deliveries in 30 minutes,
confirming 60,480/hour. The older 70,560/hour estimate is not supported by
peer broadcast delivery and must not be used for capacity or cost projection.
Protocol frames, acknowledgements, presence, and other ride events remain
separate provider traffic.

## Database and resource evidence

After the isolated runs and cleanup:

- PostgreSQL reported zero waiting locks, zero deadlocks, and zero temporary
  files or bytes.
- Six public ride tables were present; all six had RLS enabled.
- No public ride-table RLS policy grants row access. Direct client grants are
  present, but RLS therefore defaults to deny; normal ride operations use the
  authenticated Edge Function boundary.
- `realtime.messages` had two private-channel policies.
- No invalid public index was present.
- Ride relations occupied approximately 416 KiB after cleanup and contained no
  live ride rows.
- `pg_stat_statements` was available. Its cumulative local snapshot contained
  58 statements, 179 calls, no temporary blocks written, and a maximum mean
  execution time of 428.22 ms. This cumulative snapshot is not a per-action
  production latency claim.

The full default local Supabase stack was unstable inside Docker's roughly
2.8 GiB allocation: Auth restarted, Vector repeatedly restarted, and Analytics
consumed substantial CPU. Qualification therefore retained only PostgreSQL,
Auth, REST, Realtime, Kong, and the current Edge Function. At an idle snapshot,
the essential containers used roughly 524 MiB combined, excluding the Edge
runtime; the harness peaked around 405 MiB in the 50-client run.

## Findings and operating assumptions

1. The release's historical seven-rider group assumption is supported by the
   isolated 30-minute result.
2. Ten riders are supported by the strongest available evidence: a zero-failure
   30-minute run and a two-hour run above 99% delivery with successful token
   refresh, reconnects, End, and cleanup.
3. Fifteen riders passed a bounded 10-minute run but lacks endurance evidence.
   Do not advertise sustained 15-rider capacity from this result alone.
4. Twenty and 50 riders are not supported by this local configuration. Delivery
   collapse persisted even though every scheduled channel replacement
   succeeded, so reconnect failure alone does not explain the boundary.
5. This is an isolated loopback baseline, not a production-Supabase capacity
   guarantee. Hosted Realtime limits, internet latency, device radios, and
   production billing require separate validation and monitoring.
6. Google request volume and monetary projections belong to `RG-010`; this
   workload intentionally generated zero Google API calls.

## Known limitations

- Container statistics are local and resource-constrained, not hosted-provider
  metrics.
- Database statistics are cumulative snapshots after Docker restarts rather
  than per-profile captures.
- The harness exercises simultaneous scheduled channel replacement but not an
  OS-killed phone process. Device/process recovery remains in the lifecycle and
  Android Auto validation tasks.
- No physical-device CPU, battery, or thermal claim is made here.
- The 20-rider boundary must be reproduced in a suitably provisioned isolated
  hosted environment before deciding whether it is a product or local-runtime
  ceiling.

## Release recommendation

Use seven riders as the conservative supported group assumption for the first
release. Treat ten riders as tested engineering headroom, not a store claim.
Do not claim support for 15 or more riders until hosted-isolated and device
evidence is available. Add provider usage/budget alerts and cost projections in
`RG-010` before production rollout.
