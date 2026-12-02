# RideGether Navigation Capability and Gap Matrix

**Owner task:** `RG-008`

**Reviewed baseline:** `feat/live-rider-markers` at `e2a4c6e27c820f97f858a6a3f6558ccf950cea57`, plus the uncommitted RG-042 End-navigation/mute corrections in the clean publish clone

Status meanings:

- **Implemented:** source and focused automated evidence exist; the manual-evidence column still controls release claims.
- **Partial:** a bounded implementation exists, but the complete product contract or required platform evidence does not.
- **Planned:** the frozen master plan defines the work, but the capability is not implemented.
- **Deferred:** outside the current delivery horizon.

## Authority model

1. Google Places/Routes supplies place data, traffic-aware route candidates, route tokens, polylines, distance, and duration through server-side `ride-api-v2` calls.
2. PostgreSQL plus `ride-api-v2` owns the group ride, selected canonical route row, and `active_route_version`. Clients cannot make a local route canonical.
3. Dart `RideSessionController` owns the app's authoritative in-process ride/session projection. The application-owned Flutter runtime projects only safe state to Android Auto.
4. Dart `NavigationSessionController` owns this device's permission gate, local progress, deviation detection, forward-rejoin state, audio preference, and guidance lifecycle.
5. Google Navigation SDK owns native route loading, map rendering, road-snapped location, and turn-by-turn guidance on the device. A local rejoin route does not replace the canonical group route.

## Capability matrix

| Capability | Disposition | Authoritative owner | Platform coverage | Source and automated evidence | Required manual evidence / limitation | Owning task |
|---|---|---|---|---|---|---|
| Place search and details | Implemented | Google Places via `ride-api-v2`; phone draft holds selection | Android phone; car direct input absent; iOS unbuilt | `route_helpers.ts`, `ride_api.dart`, `ride_api_test.dart`, `route_helpers_test.ts` | Isolated-key request counts, error recovery, physical UI/accessibility | `RG-010`, `RG-027` |
| Current-location origin | Implemented | Phone permission/location service; validated draft sent to backend | Android phone | permission/disclosure tests, Create flow tests | Fresh-install precise/background permission matrix | `RG-029`, `RG-033` |
| Traffic-aware route candidates | Implemented for initial selection | Google Routes API through `ride-api-v2`; chosen candidate becomes canonical | Android phone; phone-prepared car handoff | `computeRouteCandidates` uses `TRAFFIC_AWARE_OPTIMAL` and alternatives; route helper/API/flow tests | Real request/cost evidence and traffic behavior on road remain unproven | `RG-010`, `RG-011` |
| Motorcycle/car travel mode | Implemented | Ride waiting-state travel mode; Google route request and SDK mapping | Android phone and guidance | `route_helpers.ts`, `google_navigation_service.dart`, service/API tests | Physical motorcycle/car route comparison | `RG-011` |
| Initial alternative-route display and selection | Implemented | Phone chooses; backend leader-authorized `select_route` stores version | Android phone; Android Auto only receives prepared summary | route-choice/picker screens, route API/session/widget tests, route-selection RPC pgTAP | Physical selection and exactly-once handoff under Task 9 | `RG-004` |
| Create with selected route | Implemented | Independent operation journal plus backend canonical route | Phone and phone-prepared Android Auto | prepared-operation tests, Edge contracts, operation pgTAP | Full DHU exactly-once Create remains pending | `RG-004` |
| Canonical route storage and version 1 | Implemented | `ride_routes` and `rides.active_route_version` | All clients through state response | route migrations/RPC, `canonical_route.dart`, API/session/pgTAP tests | Isolated integration is green; production rollout remains gated | `RG-030` |
| Waiting-room route changes | Implemented for leader before Start | Backend leader authorization; selection clears/replaces waiting selection | Android phone | `select_route`, `set_travel_mode`, waiting-room and API tests | Multi-device waiting-room refresh on physical devices | `RG-004`, `RG-033` |
| Leader Start with canonical route | Implemented | Backend waiting-to-active transition; Dart session projection | Phone and Android Auto shared runtime | session/controller/Edge/operation tests | Concurrent phone/car Start and physical convergence pending | `RG-004` |
| Join waiting ride | Implemented | Backend membership plus ride state | Phone and prepared Android Auto | `late_join_routing_test.dart`, API/session/UI tests | Two-device/DHU validation pending | `RG-004` |
| Join already-active ride | Implemented | Backend returns current active route/version | Phone and prepared Android Auto | late-join and ride-state tests | Physical late join and guidance recovery pending | `RG-004` |
| Route progress calculation | Implemented locally | Dart projects road-snapped samples onto canonical polyline | Android phone; safe navigation info projected to Android Auto | `route_geometry.dart`, controller/progress tests, Android nav mapper tests | Road accuracy and long-run performance evidence pending | `RG-002`, `RG-011` |
| Native turn-by-turn guidance | Implemented on Android | Google Navigation SDK, orchestrated by Dart | Android phone and Android Auto map/template | Google service/controller/UI tests and Android template tests | Signed build, road, thermal, and real-vehicle evidence pending | `RG-002`, `RG-032`, `RG-033` |
| 2D navigation map | Implemented | Google Navigation SDK display options | Android phone/DHU | `google_navigation_host_test.dart` proves 3D buildings disabled | Physical visual/performance validation pending | `RG-002`, `RG-027` |
| GPS searching/loss/recovery | Implemented locally | Google SDK GPS events plus Dart state | Android phone; car consumes resulting projection | service/controller/UI tests | Tunnel, urban-canyon, lock/background device cases pending | `RG-011`, `RG-033` |
| Off-route detection | Implemented locally | Dart controller: 60 m deviation, three samples by default | Android phone runtime; state reflected in UI/car projection | `navigation_session_controller.dart` and controller tests | Threshold false-positive and road evidence pending | `RG-011` |
| Forward rejoin point | Implemented locally | Dart selects at least 250 m, targeting about 500 m ahead; canonical route is unchanged | Android phone guidance; Android Auto follows same SDK state | `rejoin_planner.dart`, planner/controller tests | Road geometry, blocked-road, and repeated-deviation evidence pending | `RG-011` |
| Return from rejoin to canonical route | Implemented locally | Dart requires three on-route forward samples, then reloads stored route token | Android phone/Android Auto shared navigation | controller/service tests | Route-token freshness and road recovery evidence pending | `RG-011` |
| Google SDK dynamic reroute/traffic reaction | Partial and uncharacterized | Google SDK may alter local guidance; RideGether canonical authority does not automatically change | Android phone/DHU | No authoritative behavior test; initial candidates are traffic-aware | Must measure ETA/route changes and prove surfaces do not silently diverge | `RG-011` |
| Active-ride canonical route replacement/versioning | Planned | Future backend atomic monotonic version | Future phone/Android Auto | Current Edge handler explicitly returns `active_route_change_not_enabled` | No implementation; concurrency/reconnect contract required | `RG-014`, `RG-015` |
| Same-destination reroute after closure/congestion | Planned as leader-authorized replacement | Future backend version plus leader decision | Future phone/Android Auto | Local rejoin exists, but cannot replace group route | Controlled closure/congestion tests required | `RG-011`, `RG-014`, `RG-015` |
| Active destination change | Planned | Future backend route version and destination metadata | Future phone/Android Auto | No active-destination mutation path | Preserve ride/membership/events across change | `RG-014`, `RG-015` |
| Member destination proposal | Planned | Future backend proposal lifecycle; leader decides | Future phone/Android Auto | No implementation | Authorization, expiry, idempotency, recovery needed | `RG-041`, `RG-014`, `RG-015` |
| Multiple destinations and ordered waypoints | Planned | Future canonical itinerary/version | Future phone/Android Auto | Current canonical model has one destination and no waypoint list | Late join and progression contract needed | `RG-038` |
| Planned group stops | Planned | Future first-class ride lifecycle | Future phone/Android Auto | No implementation | Must remain distinct from SOS and Regroup | `RG-039` |
| Along Route search and detour insertion | Planned | Future backend/leader-authorized itinerary update | Future phone/Android Auto | No implementation | Google cost, driving restrictions, and route-version rules needed | `RG-040` |
| Left-behind rider detection | Planned | Future backend/group-safety state | Future phone/Android Auto | Live position/stale state exists; no detector | Threshold/hysteresis and multi-rider field tests required | `RG-012` |
| Rider-requested Regroup | Planned | Future ride-scoped state; leader response controls outcome | Future phone/Android Auto | No lifecycle implementation | Multi-rider authorization and terminal cleanup required | `RG-013` |
| Local End navigation while ride remains active | Implemented; RG-042 verification pending | Dart guidance lifecycle plus AndroidX host callback | Android phone/DHU | RG-042 coordinator/native callback tests; Android suite 80/80 | End behavior physically passed; final muted spoken-guidance check awaits phone reconnect | `RG-042` |
| Navigation audio mute | Implemented; RG-042 verification pending | Dart preference synchronized to native Google Navigator | Android phone/DHU | controller/UI/projection tests plus RG-042 projected-state enforcement regression | Direct spoken-guidance observation remains pending; message/SOS audio stays separate | `RG-042` |
| Phone-prepared Android Auto Create/Join | Implemented, not release-proven | Dart prepared-operation controller and backend operation journal | Android phone + DHU | Tasks 1-8 suites, Android car flow/router/runtime tests, pgTAP | Complete Task 9 matrix pending | `RG-004` |
| Direct car destination search/route/code input | Planned after Task 9 | Dart/shared runtime with backend authority | Future Android Auto | No direct template implementation | Design must cover voice, parked/driving restrictions, and bounded stack | `RG-005`, `RG-006` |
| Android Auto canonical active-navigation stack | Implemented, validation incomplete | Dart ride state projected to native router | DHU; real vehicle unproven | car router/flow/navigation template tests | Task 9 and Play-installed vehicle checks pending | `RG-004`, `RG-032` |
| Process-death route/session recovery | Implemented foundation, device evidence incomplete | Auth restore then backend ride/member/route validation in Dart | Android phone/car cold start | runtime/bootstrap/store/recovery tests | Phone-first, car-only, reboot, and reconnect matrix pending | `RG-004`, `RG-033` |
| Offline guidance and pending synchronization | Partial | Google SDK may retain guidance; Dart retains bounded pending alert state | Android phone/car | alert/offline acknowledgement tests; no complete offline route contract | Network-loss duration, route-token, late event, and recovery behavior pending | `RG-033` |
| Deep links, App Links, Universal Links, QR Join | Planned | Validated Join preview in Dart/backend | Future Android/iOS/web | No verified-link implementation | Query/path compatibility, hostile input, cold/warm start required | `RG-016` |
| Android closed-app safety push | Planned | Future server event delivery; ride authorization remains backend-owned | Future Android/Android Auto | In-process Realtime exists; no terminated-app push | Token lifecycle and stale-ride suppression required | `RG-017` |
| iOS phone navigation | Partial preparation only | Future Dart session plus required native iOS bridge | iOS unbuilt | Info.plist/config contract tests only | Requires macOS/Xcode, Google iOS key, native navigation/alerts/recovery | `RG-018`, `RG-019` |
| Android/iOS route interoperability | Planned verification | Shared backend canonical route | Future mixed devices | No iOS runtime evidence | Mixed leader/member matrix required | `RG-020` |
| CarPlay | Deferred | Future Apple-entitled native surface observing Dart authority | None | No implementation | Requires stable iOS app and Apple entitlement | `RG-036` |

## Principal findings

1. Initial route selection is traffic-aware and versioned, but active-ride group rerouting is not implemented. Local Google/Dart rejoin behavior must not be described as a canonical group-route change.
2. Off-route detection and forward rejoin have meaningful unit coverage, but no road evidence yet validates the 60 m/three-sample thresholds, route-token freshness, or behavior under closures and congestion.
3. Waiting and active late-join routing are implemented in Dart/backend tests. Device/DHU proof remains part of Task 9.
4. Android phone and Android Auto share the same Dart ride authority. Direct car input is intentionally absent until `RG-004` is green and `RG-005` is approved.
5. iOS and CarPlay are not release-ready: Windows-side configuration contracts are present, while the required native runtime and Apple build/entitlement evidence are absent.
6. Every identified navigation gap is already owned by an approved RG task; this review found no untracked navigation scope requiring a new amendment.
