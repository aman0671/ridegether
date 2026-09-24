# Phase 13 — Supabase bill protection audit

Date: 2026-09-23

Status: **Audit complete; dashboard verification and monitoring remain manual.**

No database, Edge Function, application, or Supabase project setting was changed in this phase.

## Scope and assumptions

- The production plan treats the current organization as Free and a later move to Pro as optional. Confirm the actual organization plan in **Dashboard → Organization → Billing** before launch.
- Estimates use one active ride with seven riders and the intervals already implemented in the app:
  - active ride state refresh: 20 seconds;
  - HTTP location snapshot: 12 seconds;
  - private Realtime position broadcast: 2.5 seconds;
  - waiting-room refresh: 3 seconds.
- Supabase quotas are organization-wide unless the official documentation states otherwise. The estimates below therefore exclude any traffic from other projects in the organization.

## Current Supabase usage model

| Resource | RideGether usage | Seven-rider estimate |
|---|---|---:|
| Edge Function invocations | State polling and location snapshot persistence through `ride-api-v2` | 3,360 per active ride-hour |
| Waiting-room invocations | State refresh every 3 seconds | 700 for a 5-minute wait; 8,400 if seven riders wait for one hour |
| Realtime messages | One position broadcast per rider every 2.5 seconds; `self: false`, so each send reaches the other six riders | 10,080 sends + 60,480 deliveries = **70,560 messages per active ride-hour** |
| Realtime connections | One private ride channel per connected rider | About 7 concurrent connections |
| Database writes | Location snapshots update `last_locations`; chat/SOS and membership actions write durable rows | About 2,100 location updates per active ride-hour; snapshot writes replace current state rather than create second-by-second history |
| Database reads/egress | State responses return ride, membership, route, location, and event state | 1,260 state responses per active ride-hour; bytes must be measured in the Dashboard |
| Storage | Private `ride-avatars` bucket, JPEG/PNG, 2 MiB object limit | Low initially; 1 GB holds at most roughly 512 maximum-size objects before overhead |
| Auth MAUs | The app signs each installation/session into Supabase anonymously and reuses the existing user session | One distinct authenticated user counts once per billing cycle |
| Compute | Postgres, Auth, Storage, Realtime, and API workload for one project | Needs Dashboard CPU/memory/query monitoring; request counts alone cannot size compute |

Realtime billing counts one message sent plus one message for every subscribed client that receives it. Consequently, fan-out grows approximately with the square of group size. Chat, SOS, acknowledgements, join/leave events, reconnects, and retries add traffic beyond the steady-state estimate.

## Current plan limits and behavior

Official limits checked on 2026-09-23:

| Usage item | Free | Pro included | Behavior/risk for RideGether |
|---|---:|---:|---|
| Edge Function invocations | 500,000/month | 2,000,000/month | Steady active traffic alone equates to about 149 Free or 595 Pro seven-rider ride-hours. Waiting-room polling reduces this headroom. Every invocation counts regardless of response status; OPTIONS does not. |
| Realtime messages | 2,000,000/month | 5,000,000/month | Steady traffic alone equates to about **28 Free or 71 Pro seven-rider ride-hours**. This is the first expected quota pressure. |
| Realtime peak connections | 200 | 500 | A seven-rider ride is low risk. Peak is measured per project and summed across the organization. |
| Uncached/cached egress | 5 GB / 5 GB | 250 GB / 250 GB | Edge Function responses and Realtime delivery are uncached egress. Measure payload volume; invocation counts cannot predict bytes reliably. |
| Database | 500 MB per Free project | 8 GB disk per project included | Free projects enter read-only mode above 500 MB. `last_locations` is bounded by members, but rides, users, route data, SOS/events, acknowledgements, and rate-limit data require retention controls in Phase 18. |
| Storage | 1 GB | 100 GB | Avatars are the only current object-storage workload and have a 2 MiB bucket limit. Track stale/replaced avatars during Phase 18. |
| Auth MAUs | 50,000/month | 100,000/month | Low early-launch risk. Anonymous sign-ins still authenticate distinct users and must be monitored as MAUs. |
| Compute | Nano included | Paid compute is hourly; paid plans include $10 monthly compute credit | Compute is independent of request volume and is **not** protected by Spend Cap. Start with the smallest suitable instance and watch CPU/memory/query latency. |

On Free, Supabase does not charge overage. When a covered quota is exceeded, Supabase sends a billing-email notification and applies a grace period; continued excess can restrict the service. A Free database over 500 MB becomes read-only. Free projects can also pause after low activity, which is unsuitable for a public production SLA.

On Pro, Spend Cap is enabled by default. With it enabled, covered usage above the included quota is disallowed/restricted rather than billed until the next billing cycle. Covered items include Edge Function invocations, Realtime messages and peak connections, egress, database disk, Storage, and MAUs. Compute and explicitly provisioned add-ons are not covered. With Spend Cap disabled, the service continues and overage is billed. Supabase does not currently provide fine-grained per-item budget thresholds through Spend Cap.

## Risk assessment

| Priority | Risk | Decision for launch |
|---|---|---|
| High | Realtime position fan-out consumes the Free quota after roughly 28 seven-rider ride-hours per billing cycle. | Treat Realtime Messages as the primary capacity meter. Upgrade to Pro before a public launch expected to exceed that usage; decide deliberately whether availability or a hard cost ceiling matters more before disabling Spend Cap. |
| Medium | Waiting-room polling can consume 8,400 function calls per hour if seven riders remain on the screen. | Keep waits short operationally. Monitor Edge Function invocations; consider backoff/event-driven refresh only after measured usage justifies a code change. |
| Medium | Free-plan quota restrictions or inactivity pausing can make a production ride unavailable. | Use Free only for controlled testing. Pro is the recommended production baseline because public ride coordination needs predictable availability and backups/support. |
| Medium | Database/event/avatar retention is not fully defined. | Phase 18 must define and implement retention before broad release. Do not add destructive cleanup in this phase. |
| Low initially | Peak connections, MAUs, and avatar storage. | Monitor monthly; no architecture change is justified now. |

## Manual dashboard checklist

Before production launch:

1. Confirm the organization plan and billing email ownership.
2. Open **Organization → Usage** and record the current baseline for Edge Function Invocations, Realtime Messages, Realtime Peak Connections, Egress, Database/Disk, Storage, MAUs, and Compute.
3. If still on Free, keep release limited to testers and watch Realtime Messages after every multi-rider test day.
4. For Pro, keep Spend Cap **on** during internal testing. Before public launch, explicitly choose:
   - keep it on for a hard ceiling with the accepted risk that active rides can be restricted at quota; or
   - turn it off for ride continuity and accept metered overage.
5. Check Usage and Upcoming Invoice at least weekly during internal testing and daily for the first seven public-launch days. Supabase documents quota-exceeded emails, but Spend Cap does not offer custom 50/75/90 percent budget alerts.
6. Investigate first when either Realtime Messages or Edge Function Invocations reaches 50% of its monthly allowance before the billing cycle is halfway complete.
7. Use Dashboard Observability to track function error rates, database CPU/memory, slow/frequent queries, and egress by service. Do not log location payloads or credentials while adding observability.

## Existing application safeguards

Phase 4 already provides endpoint-specific backend rate limits and 429 responses, and Phase 5 reduced active polling/persistence frequencies. These controls reduce abuse and accidental request storms. They do not replace provider quotas: legitimate periodic location broadcasts can consume the Realtime allowance without violating a rate limit.

No code change is recommended in Phase 13. The next optimization decision should use actual Dashboard measurements from two-device and seven-rider-equivalent testing.

## Official references

- https://supabase.com/docs/guides/platform/billing-on-supabase
- https://supabase.com/docs/guides/platform/cost-control
- https://supabase.com/docs/guides/platform/manage-your-usage/edge-function-invocations
- https://supabase.com/docs/guides/platform/manage-your-usage/realtime-messages
- https://supabase.com/docs/guides/platform/manage-your-usage/realtime-peak-connections
- https://supabase.com/docs/guides/platform/manage-your-usage/egress
- https://supabase.com/docs/guides/platform/manage-your-usage/monthly-active-users
- https://supabase.com/docs/guides/platform/manage-your-usage/storage-size
- https://supabase.com/docs/guides/platform/database-size
- https://supabase.com/docs/guides/platform/manage-your-usage/compute
- https://supabase.com/docs/guides/platform/free-project-pausing
