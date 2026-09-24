# Phase 12 — Google Cloud cost protection audit

Status: **AUDIT COMPLETE — manual Google Cloud changes pending owner approval**

No code, quota, billing, key, or Cloud Console setting was changed.

## Assumptions for the initial limits

- Internal/early production launch, not a large public campaign.
- Typical ride group: about 7 riders.
- Limits should tolerate several simultaneous groups and short bursts while
  staying far below Google's default project-wide limits.
- Revisit after 14 days of real Internal Testing data and before a marketing
  launch.

## Actual Google services used

| Service | Caller and trigger | Existing protection | Audit |
|---|---|---|---|
| Maps SDK for Android | Android route-choice map and live-navigation map loads | Android package/SHA-1 restricted key | PASS; no server rate limit is possible for native map loads, so project quota/monitoring is required |
| Navigation SDK for Android | Each rider calls `setDestinations` to start/rejoin guidance | Android package/SHA-1 restricted key | WARN; a project quota is the only aggregate cost guard and an overly low limit can stop active riders from starting/rejoining |
| Places API (New): Autocomplete | Supabase `ride-api-v2`, origin/destination typing | Auth, server key restriction, 15/10s + 60/min per user | PASS/WARN; session token is supplied, but aggregate multi-account/project usage still needs a Cloud quota |
| Places API (New): Place Details | Supabase `ride-api-v2`, selected suggestion | Auth, server key restriction, 5/10s + 30/min per user | PASS/WARN; narrow field mask is used, but aggregate usage still needs a Cloud quota |
| Routes API: Compute Routes | Supabase route candidates and SOS fastest-route distance | Auth/membership, 6/min + 30/hr route options, 15-second SOS cache | PASS/WARN; both request paths use `TRAFFIC_AWARE_OPTIMAL`, so they are Compute Routes Pro billable events; aggregate quota still needed |

Not used by current production code: Compute Route Matrix, Roads API, Geocoding
API, Directions API Legacy, Places Nearby Search, Places Text Search.

## Existing cost-positive implementation

- Android and server Google keys are separated and restricted by platform/API.
- Backend key remains only in Supabase secret `GOOGLE_WEB_SERVICES_API_KEY`.
- Autocomplete and Place Details share a session token.
- Place Details requests only `id,displayName,location`.
- Route candidates request only token, distance, duration, and encoded polyline.
- SOS route summaries request only distance and duration and use a 15-second
  server cache per event/responder.
- Phase 4 backend rate limits return HTTP 429 before excessive Google calls.

## Recommended initial project quotas

These are safety starting points, not Google's defaults. Configure separate
quota entries where Cloud Console exposes them. If a daily quota is unavailable
for a service/SKU, apply the QPM limit and create usage alerts at 50%, 75%, 90%,
and 100% of the intended daily level.

| API / quota | Initial QPM | Initial daily limit | Normal 7-rider burst | Failure impact |
|---|---:|---:|---:|---|
| Places API (New) — Autocomplete | 300 | 10,000 | Tens of keystroke requests during ride setup | New ride setup search degrades; active navigation continues |
| Places API (New) — Place Details | 120 | 2,000 | Usually two selections per ride creator | New ride setup cannot complete; active navigation continues |
| Routes API — Compute Routes | 120 | 5,000 | One route-choice call plus up to roughly seven concurrent SOS responder summaries | Route choice/SOS distance may fail; already-started Navigation SDK guidance continues |
| Navigation SDK — Set destination requests | 120 | 3,000 | About seven starts, plus limited rejoin/recovery bursts | **High operational risk if exhausted:** riders cannot start or rejoin guidance |
| Maps SDK for Android — map loads | 300 | 10,000 | Route choice plus navigation surfaces across riders | Maps may appear blank; route guidance UI is impaired |

The Navigation and Maps limits deliberately have burst headroom. Do not reduce
either below 60 QPM without measured production data. Quotas are project-wide,
so multiple simultaneous rides share them.

## Billing budget recommendation

Create a project-scoped monthly alerts-only budget for the Google Cloud project:

- Internal Testing: **INR 1,000/month**.
- Early public launch: raise to **INR 3,000/month** only after reviewing the
  first 14 days of SKU-level usage.
- Actual-spend alerts: 50%, 75%, 90%, 100%.
- Forecast alerts: 75% and 100%.
- Notify billing administrators and project owners; add a monitored email or
  Cloud Monitoring notification channel used by the project owner.

A normal alerts-only budget sends notifications and does **not** stop Maps
Platform usage. Google Cloud spend-cap budgets are preview and the published
eligible-service list does not include Google Maps Platform, so API quotas and
backend controls remain the practical hard guard.

## Manual Google Cloud checklist (do not apply until approved)

1. Open Google Cloud Console and select project `ridegether-508503`.
2. Go to **Billing → Budgets & alerts → Create budget**.
3. Scope it to this project and all services; use the initial INR 1,000 monthly
   amount and alert thresholds above.
4. Go to **Google Maps Platform → Quotas** (or **APIs & Services → Enabled APIs
   & services → [API] → Quotas & System Limits**).
5. Configure the Places API (New), Routes API, Navigation SDK, and Maps SDK
   limits from the table. Do not enable unused APIs to make quota rows appear.
6. Create quota-usage alerts at 50%, 75%, 90%, and 100% for each service.
7. In **Billing → Reports**, group by **Service**, then **SKU**. Confirm the
   expected SKUs are Maps SDK/Dynamic Maps as applicable, Navigation Request,
   Autocomplete/Place Details, and Compute Routes Pro.
8. Review after every Internal Testing round and after 14 days; raise only the
   quota that has legitimate sustained usage.
9. If Navigation or Maps reaches 75%, investigate before lowering or exhausting
   it because those limits can interrupt riders. For Places/Routes, the app
   should surface setup/distance failures while existing guidance remains usable.

## Official references used

- Google Cloud budgets: https://docs.cloud.google.com/billing/docs/how-to/budgets
- Google Maps Platform quotas: https://developers.google.com/maps/faq
- Routes usage and quotas: https://developers.google.com/maps/documentation/routes/usage-and-billing
- Places usage/billing: https://developers.google.com/maps/documentation/places/web-service/usage-and-billing
- Google Maps Platform SKU triggers: https://developers.google.com/maps/billing-and-pricing/sku-details
- India pricing: https://developers.google.com/maps/billing-and-pricing/pricing-india

## Release gate

Phase 12 audit: **PASS WITH MANUAL ACTION**. Backend protections are present and
API usage is cost-conscious. Production launch remains WARN until the project
budget, per-API quotas, and usage alerts are confirmed in Google Cloud Console.
