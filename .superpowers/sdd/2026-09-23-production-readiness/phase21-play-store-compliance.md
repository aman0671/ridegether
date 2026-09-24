# Phase 21 — Google Play compliance preparation

Status: **Factual answers prepared; three launch blockers remain**

## Data Safety facts

| Category | RideGether behavior |
|---|---|
| Precise location | Collected during an active ride for navigation, live rider positions, route progress, SOS responder routing, and safety alerts. Sent to Supabase and displayed only to members of the same active ride. Google Navigation/Maps SDKs also process location to provide navigation. |
| Personal information | User-entered display name and optional profile photo. Authentication creates a persistent anonymous Supabase user identifier. |
| User content | Private ride chat messages and SOS events/acknowledgements. Chat is deleted when the ride ends; SOS currently has no automatic retention limit. |
| Routes/places | Origin, destination, selected route, travel mode, and ride lifecycle are stored for ride operation. Google Places/Routes process place and route requests through the backend. |
| Security signals | Google Play Integrity verdict information is processed for abuse prevention. Integrity tokens are not retained in application logs. |
| Ads | No ads SDK or ads are currently present. Declare **No ads** for this build. Revisit after Phase 11. |
| Purchases | No Google Play Billing client or purchasable product is currently active. Do not claim paid products until Phase 10 is implemented and tested. |
| Encryption | App traffic is HTTPS-only; Android cleartext traffic is disabled. |
| Deletion | No user-accessible account deletion mechanism exists yet. Do not claim account deletion support. |

Data Safety answers must be updated again after Billing, Ads, account deletion, and retention cleanup are implemented.

## App access

- The phone app automatically signs in anonymously; reviewers do not need supplied credentials.
- A reviewer can create a ride with a display name, origin, and destination, or join using a code created on another device.
- Navigation testing requires location permission and a physical/emulated location.
- Android Auto testing requires the phone app to have an active ride and a compatible host/DHU.

## Audience and content

- Intended audience: adults using motorcycles/scooters or cars for group road travel.
- The app is not designed for children.
- Content-rating answers must disclose private user-to-user custom messages, location sharing, and emergency/SOS communication. Final questionnaire classifications must be selected in Play Console rather than guessed here.

## Location declaration

RideGether declares fine and background location. Background use supports live rider positions, route progress, and ride safety alerts during a user-started active ride when the phone app is not visible. It is core functionality and is not used for advertising.

Google requires a separate prominent in-app disclosure before the runtime background-location prompt, plus a declaration and demonstration video. The current app does not yet show that disclosure. Proposed disclosure text:

> RideGether collects location data to provide live rider positions, route progress, and ride safety alerts during an active ride, even when the app is closed or not in use. Your location is shared only with riders in the same active ride and is not used for advertising.

Official guidance: [Background location requirements](https://support.google.com/googleplay/android-developer/answer/9799150), [prominent disclosure guidance](https://support.google.com/googleplay/android-developer/answer/11150561).

## Account deletion

RideGether automatically creates a persistent anonymous Supabase account. Treat this as account creation for the conservative Play-policy interpretation. Before production, add both:

1. An in-app deletion request/action.
2. A functional public web page where users can request deletion.

Deletion must cover the Supabase auth account, avatar object, memberships/personal display data, and data governed by the approved retention policy. Official guidance: [Google Play account deletion requirements](https://support.google.com/googleplay/android-developer/answer/13327111).

## Privacy policy

A final policy must name the same RideGether developer/entity shown in Play Console and accurately cover location, display names, avatars, chat, SOS, routes, Supabase, Google Maps/Navigation/Places/Routes, Play Integrity, retention, deletion, security, and contact information. It must be hosted at an active non-editable public URL and linked both in the app and Play listing.

## Launch blockers

1. Add the prominent background-location disclosure before the runtime permission request.
2. Implement account deletion in the app and provide its public request URL.
3. Publish and link a final privacy policy with the chosen developer identity/contact information.
