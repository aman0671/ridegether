# RideGether

RideGether helps groups navigate together, share live rider positions, and communicate during a ride. The Flutter app is in [`ridegether_v2`](ridegether_v2/).

## Roadmap

The [master execution plan](docs/RIDEGETHER_MASTER_EXECUTION_PLAN.md) is the full roadmap, including task status, dependencies, acceptance criteria, test coverage, and release gates. The items below describe planned features and ongoing work.

| Workstream | Planned experience |
| --- | --- |
| Android Auto ride setup (`RG-001`, `RG-003`–`RG-006`) | Prove the current phone handoff flow, then let riders search for a destination, choose a route, and create or join a ride from the car display. After initial setup, riders can do this without handling the connected phone. The leader starts a created ride separately. |
| QR, links, and Join (`RG-016`) | Share a ride as a code, link, or QR. A scan or verified app link opens a Join preview for a waiting or active ride, with a browser or store fallback if the app is missing. |
| Multiple destinations and ordered stops (`RG-038`, `RG-039`) | Add, remove, and reorder intermediate stops, then handle arrival, skip, and resume. Riders joining later get the remaining itinerary. |
| Route editing and Along Route search (`RG-014`, `RG-015`, `RG-040`, `RG-041`) | On mobile and Android Auto, find a new destination or a stop for fuel, food, or rest. Riders can propose changes. The leader confirms changes to the shared route, and the group stays in the same ride. |
| Navigation and group safety (`RG-002`, `RG-011`–`RG-013`, `RG-017`, `RG-042`, `RG-043`) | Validate traffic-aware guidance, rerouting, and power use. Extend group safety with left-behind detection, rider-requested regrouping, and closed-app safety notifications. |
| Android release and security (`RG-007`–`RG-010`, `RG-021`–`RG-023`, `RG-027`–`RG-034`) | Validate reliability, scale, quotas, privacy, account deletion, and store compliance. Qualify a Play-installed build on a real vehicle before Android production release. |
| iOS and CarPlay (`RG-018`–`RG-020`, `RG-035`, `RG-036`) | Bring the phone experience to iOS, verify Android/iOS rides together, and pursue CarPlay as a separate entitlement and release. |
| Later product decisions (`RG-024`–`RG-026`, `RG-037`) | Evaluate abuse prevention, subscriptions, ads or premium options, and other post-release ideas. |

See the [shared route editing design](docs/superpowers/specs/2026-11-29-shared-route-editing-design.md) for how mobile and Android Auto will share destination, stop, and proposal state.
