# RideGether Google API Quota and Cost Audit

Date: 2026-11-16
Task: `RG-010`
Status: approved key restrictions, quota controls, and budget alerts applied and verified; Play navigation/certificate/browser evidence pending

No API key value is recorded in this document.

## Configured Google surfaces

| Surface | Credential boundary | Current calls | Required API restriction |
|---|---|---|---|
| Android phone / Android Auto | `MAPS_API_KEY`, injected into the Android manifest from ignored `secrets.properties` | Maps/Navigation SDK; one destination for the canonical route and another destination request when forward rejoin is required | Android application restriction for `app.ridegether.mobile` and every accepted signing-certificate SHA-1; API restriction to the Android Maps/Navigation APIs actually used |
| `ride-api-v2` | `GOOGLE_WEB_SERVICES_API_KEY`, read only from the Edge Function environment | Places API (New) Autocomplete and Place Details; Routes API `computeRoutes` for route candidates and SOS summaries | API restriction to Places API (New) and Routes API only; never an Android application restriction |

The Android package ID is `app.ridegether.mobile`. The repository does not
contain `google-services.json`, and the Android key value is not stored in
tracked source. `ride-api-v2` is the only server component that receives the
web-services key.

## Authenticated project evidence

Read-only Google Cloud queries on 2026-11-16 established:

- The application project is `ridegether-508503`, project number
  `901213263880`. The ignored Android configuration contains that same
  non-secret project number.
- A second accessible project named `ridegether` has project number
  `586271541827`, but it has none of the Maps, Navigation, Places, or Routes
  services used by the app and is not the current app project.
- The ignored local Android key matches exactly one Cloud key, displayed as
  `RideGether Android Key`.
- The ignored isolated-backend key matches exactly one Cloud key, displayed as
  `RideGether Backend Key`.
- `RideGether Backend Key` is limited to Places API (New) and Routes API and
  has no client application restriction. This is the expected compromise for
  hosted Supabase Edge Functions without fixed egress.
- `RideGether Android Key` is Android-application restricted to
  `app.ridegether.mobile`. It includes the current local debug SHA-1, the
  configured upload SHA-1, the recorded Play App Signing SHA-1, and three
  additional registered SHA-1 fingerprints. Those additional fingerprints
  must be classified before removal.
- Following explicit approval on 2026-11-16, Places API (New) was removed from
  the Android key. Its effective API targets are now exactly Maps SDK for
  Android and Navigation SDK for Android. All six package/SHA restrictions
  were preserved unchanged.
- A separate browser-restricted key permits Maps, Places, and Routes only from
  the production Netlify origin and local development origin. It belongs to
  the earlier web surface and must not be deleted until the retained website
  behavior is reviewed.
- Billing is enabled, the billing account is open, and its currency is INR.
  This supports—but does not by itself conclusively prove—the remaining
  eligibility rules for India pricing.

Aggregate Cloud Monitoring request counts for the preceding 30 days were:

| Service | Requests |
|---|---:|
| Routes API | 6 |
| Places API (New) | 17 |
| Navigation SDK | 3 |
| Maps SDK for Android backend | 7 |

No application payload, coordinate, user identifier, or credential value was
read or recorded for this usage check.

### Current effective quotas

| Service/method | Per-minute project quota | Daily project quota |
|---|---:|---:|
| Routes `computeRoutes` | 3,000 | 500 |
| Places Autocomplete | 12,000 | 5,000 |
| Places Place Details | 600 | 1,000 |
| Navigation Set Destination | 30,000 | 2,500 |
| Navigation Set Destination with Route Token | 30,000 | 2,500 |

The daily limits were applied following explicit approval on 2026-11-16. A
fresh independent read confirmed every effective value shown above. Per-minute
limits were intentionally left unchanged.

### Post-change debug regression

On 2026-11-16, the connected debug build `1.0.0+25` started with the isolated
backend and reported no startup crash, connectivity, or API-key authorization
marker. The tester then completed destination selection, route preview, ride
creation, and Start Ride on the phone. The isolated database independently
contained exactly one active ride and one route row for that active ride. After
ADB reconnected, the application remained running and exposed the active
navigation `Unmute` control. The bounded post-guidance capture contained zero
fatal, Maps authorization, API-key authorization, or backend-connectivity
errors. End Ride then returned the isolated database to zero rides, zero active
rides, and zero route rows, with no fatal, API-key, or connection-refused
marker.

### Play-installed startup regression

The internal-testing installation was independently identified as version
`1.0.0+25`, installed by `com.android.vending`. It launched to the normal
Create/Join surface with no white screen, temporary-unavailability screen,
Flutter-engine failure, fatal marker, or API-key authorization marker in the
bounded startup capture. The locally available Android signing tool cannot
decode the Play APK's hybrid PQC signer under the installed Java runtime, so
this run does not replace Play Console certificate evidence. Full
Play-installed Maps/Navigation execution remains gated by the compatible
production backend rollout: production `ride-api-v2` version 14 lacks the
prepared-route contract, and production writes or deployment were not used as
a shortcut.

### Billing budget

The Cloud Billing Budget API was enabled for the RideGether project and the
budget `RideGether monthly API budget` was created following explicit approval.
A fresh read using `ridegether-508503` as the quota project verified all of the
following without exposing billing-account or payment identifiers:

- INR 1,000 monthly amount;
- scope restricted to project number `901213263880` only;
- notification thresholds at 50%, 80%, and 100%;
- default IAM email notifications enabled; and
- no Pub/Sub notification integration.

This budget is an alerting control, not a hard spending cap.

Hosted Supabase Edge Functions do not provide a stable egress IP. Therefore an
IP application restriction cannot safely be added to the server key without a
separate fixed-egress proxy or hosting change. Until then, the minimum safe
configuration is a dedicated server key, API restrictions, conservative
service quotas, budget alerts, secret storage in Supabase, and rotation on any
suspected exposure.

## Source call inventory

### Places API (New)

- Autocomplete starts after three characters and uses a 300 ms debounce.
- Each input field keeps one session token through Autocomplete and its selected
  Place Details request, then rotates the token.
- Place Details requests only `id`, `displayName`, and `location`, keeping the
  response in the Essentials field set.
- Server limits are 15 searches per 10 seconds and 60 per minute per user, and
  5 details calls per 10 seconds and 30 per minute per user.
- Abandoned autocomplete sessions remain billable request-by-request.

### Routes API

- Route preview and leader route options each make one `computeRoutes` request
  and request alternatives, a route token, distance, duration, and polyline.
- SOS route summary makes one `computeRoutes` request per responder/cache miss.
  The database cache is per SOS event and responder with a 15-second TTL; the
  client retries no more often than every 30 seconds.
- All requests use `TRAFFIC_AWARE_OPTIMAL`. `DRIVE` therefore bills as Compute
  Routes Pro. `TWO_WHEELER` bills as Compute Routes Enterprise, the higher SKU.
- Prepared route preview and ordinary route options share a server limit of 6
  per minute and 30 per hour per user.
- No automatic network retry exists inside the Google fetch helper. A user
  retry produces a new Google request.
- SOS summaries do not currently have an equivalent explicit per-user server
  rate limit. The short cache and client interval bound a normal client, but an
  abusive authenticated client can still create avoidable cost. This is the
  highest-cost server path requiring a control decision before production.

### Navigation SDK

- Loading the canonical route requests one destination using the server-created
  route token.
- A forward-rejoin route requests one additional destination.
- Starting guidance, traffic updates, and deviations after a destination has
  been fetched are not separate Navigation Request charges under Google's
  current documentation.

## Current public pricing reference

Pricing is conditional on the billing account qualifying for India pricing and
must be rechecked in the billing account before release. Prices below are USD
per 1,000 billable events after the monthly free-usage cap.

| SKU (India) | Monthly free cap | First paid tier |
|---|---:|---:|
| Autocomplete Requests | 70,000 | $0.85 |
| Place Details Essentials | 70,000 | $1.50 |
| Compute Routes Pro (`DRIVE` with traffic-aware optimal) | 35,000 | $3.00 |
| Compute Routes Enterprise (`TWO_WHEELER`) | 7,000 | $4.50 |
| Navigation Request | 7,000 destinations | $8.00 |

Official references:

- https://developers.google.com/maps/billing-and-pricing/pricing-india
- https://developers.google.com/maps/billing-and-pricing/sku-details
- https://developers.google.com/maps/documentation/places/web-service/session-pricing
- https://developers.google.com/maps/documentation/routes/usage-and-billing
- https://developers.google.com/maps/documentation/navigation/android-sdk/pricing
- https://docs.cloud.google.com/api-keys/docs/add-restrictions-api-keys
- https://supabase.com/kb/troubleshooting/why-supabase-edge-functions-cannot-provide-static-egress-ips-for-whitelisting-3d78b0

## Conditional monthly cost model

The model uses the conservative assumptions of two place selections per ride,
six autocomplete requests per selection, one server route preview per ride,
and seven riders each loading one Navigation destination. It excludes rejoin,
SOS, abandoned search, repeated route preview, taxes, currency conversion, and
other billing-account projects. Free caps apply per SKU/billing rules and can
change.

| Ride sessions/month | Autocomplete | Details | Server route | Navigation destinations | Estimated India PAYG after caps |
|---:|---:|---:|---:|---:|---:|
| 1,000 | 12,000 | 2,000 | 1,000 | 7,000 | $0 |
| 10,000 | 120,000 | 20,000 | 10,000 | 70,000 | about $546.50 for `DRIVE`; about $560.00 for `TWO_WHEELER` |
| 100,000 | 1,200,000 | 200,000 | 100,000 | 700,000 | about $6,894.50 for `DRIVE`; about $7,118.00 for `TWO_WHEELER` |

Navigation destinations dominate these scenarios. A single rejoin adds one
Navigation destination. An unresolved SOS can add up to approximately 120
server route requests per hour per responder with the current 30-second client
interval, so the table must not be treated as a worst-case ceiling.

## Remaining Cloud Console actions

Before this task can be marked done:

1. Classify the three extra Android SHA-1 registrations and remove only those
   proven obsolete.
2. Complete the Play-installed Maps/Navigation functional regression after the
   compatible production backend and release candidate are approved. Play
   provenance and startup are verified, but production version 14 cannot run
   the prepared-route flow and was not modified for this audit.
3. Review the retained browser key against the website deployment decision.
4. Confirm billing-account country/India eligibility in the Payments profile;
   the API exposes INR currency but not the country decision.
5. Decide whether to add fixed egress before requiring an IP restriction on the
   server key.
6. Review enabled-but-unreferenced Maps services before disabling them. Several
   may be platform-managed dependencies, so absence of a direct source call is
   not sufficient evidence for immediate removal.

## Recommended production controls

- Add an authenticated server limit for `sos_route_summary`, retain its
  fail-soft emergency behavior, and recompute only after meaningful responder
  or SOS-location movement or a longer bounded TTL.
- Preserve the current Places session-token lifecycle and field masks.
- Keep route preview explicit; never poll it and never retry it automatically.
- Emit metric counters by action and normalized Google status, never key or
  request credential data.
- Start with quotas close to expected launch usage and review them before
  raising limits.
