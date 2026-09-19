# RideGether operating-cost reference

Cost optimization is outside the current five-step delivery sequence. This file
retains the seven-rider calculation for later capacity and billing work.

Pricing checked on 2026-09-19. The baseline assumes one active ride lasting one
hour, seven connected riders, a 2.5-second position broadcast, a 12-second
location snapshot, a five-second state refresh, and one normal Navigation SDK
destination request per rider.

## Supabase usage per group ride-hour

- Position sends: `7 × 3,600 / 2.5 = 10,080` broadcasts.
- Supabase counts one sent message plus one per receiver. With six receivers,
  each position broadcast counts as seven messages: `70,560` Realtime messages.
- Location snapshots: `7 × 3,600 / 12 = 2,100` Edge Function calls.
- State refreshes: `7 × 3,600 / 5 = 5,040` Edge Function calls.
- Total Edge Function invocations: approximately `7,140` per ride-hour, plus a
  small number of create/join/start/message calls.
- Peak Realtime connections: seven.

| Plan | Included Realtime | Included Edge calls | Approx. included 7-rider ride-hours |
|---|---:|---:|---:|
| Free | 2 million/month | 500,000/month | 28 hours, limited by Realtime |
| Pro | 5 million/month | 2 million/month | 70 hours, limited by Realtime |

Pro starts at USD 25/month for one Micro project after its compute credit.
Realtime overage is sold in one-million-message packages at USD 2.50, so each
package covers about 14 additional seven-rider ride-hours. Edge overage is USD 2
per one-million-invocation package.

| One-hour rides/month | Realtime messages | Edge invocations | Expected Supabase cost |
|---:|---:|---:|---:|
| 10 | 705,600 | 71,400 | USD 0 on Free |
| 25 | 1,764,000 | 178,500 | USD 0 on Free |
| 70 | 4,939,200 | 499,800 | USD 25 on Pro |
| 100 | 7,056,000 | 714,000 | About USD 32.50 on Pro |

## Google Maps Platform

A normal seven-rider ride creates seven Navigation Request events. For an
India-eligible billing account, the current free cap is 7,000 requests/month,
followed by USD 8 per 1,000. A navigation restart or off-route rejoin can add
another request.

Creating one ride normally adds one Routes Compute Routes request and two Place
Details requests. The India free caps are much higher than expected early usage.

## Deferred optimization ideas

- Replace the five-second full-state poll with reconnect-driven refresh plus a
  slower safety poll.
- Measure an adaptive position interval against marker smoothness.
- Record Navigation SDK destination-request counts.
- Add Supabase and Google Cloud quota alerts.

Official pricing references:

- https://supabase.com/docs/guides/platform/manage-your-usage/realtime-messages
- https://supabase.com/docs/guides/platform/billing-on-supabase
- https://supabase.com/pricing
- https://developers.google.com/maps/billing-and-pricing/pricing-india
- https://developers.google.com/maps/billing-and-pricing/sku-details
- https://developers.google.com/maps/documentation/places/web-service/session-pricing
