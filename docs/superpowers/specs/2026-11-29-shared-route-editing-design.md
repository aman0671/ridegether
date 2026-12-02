# Shared route editing on mobile and Android Auto

RideGether members can suggest changes from either surface. The leader can propose or approve a replacement final destination, add/remove/reorder intermediate stops, and insert a place found along the route. A suggestion never changes guidance by itself. The same controls and outcomes are available on mobile and Android Auto once setup is complete. Begin with parked-only car editing and text entry. Continue to display the current itinerary and guidance while driving.

## Authority and continuity

The existing roadmap makes the backend authoritative for group routes. A phone-only editor would leave the leader reaching for the phone, and independent phone and car editors could submit competing route versions. Both interfaces will use one Dart controller and backend contract. Start with a read-only preview, then add a transactional, version-checked application of the chosen change. Reuse the ride ID, membership, live locations, messages, and SOS. Retain the previous route until the replacement is committed. An outdated preview or proposal has to be refreshed; replaying a confirmed operation cannot create another version. Connected, late-joining, and reconnecting riders obtain the accepted itinerary from the same ride state.

## Delivery order

1. `RG-014` adds active-ride previews and atomic, leader-authorized route replacement with stable operation IDs. Resolve the destination on the service, using current leader position for preview.
2. `RG-041` adds member proposals and leader approval/rejection. A proposal references the route version it was prepared against. Approval and the route change form one transaction.
3. `RG-038` and `RG-039` add ordered stops, remaining stops, and arrival, skip, and resume. The final destination remains distinct from intermediate stops.
4. `RG-040` adds Along Route search with detour estimates. Adding a result uses the same stop and proposal contract. Start with existing provider quotas and measure requests in isolation.
5. `RG-015` and the relevant stop/search tasks deliver mobile and Android Auto controls backed by the same state, with independent interface verification and a two-rider phone/DHU scenario. Direct car Create/Join remains under `RG-005` and `RG-006`.

Reuse the existing roadmap dependencies and isolated test environment. Validation must cover stale previews, competing changes, authorization, recovery, and navigation continuity. Real-vehicle and iOS validation follow their existing roadmap gates.
