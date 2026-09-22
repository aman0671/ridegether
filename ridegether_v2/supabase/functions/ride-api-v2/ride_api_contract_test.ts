import { assertEquals } from "jsr:@std/assert@1";
import {
  type CreateRideEventInput,
  type CreateRideInput,
  handleRideApiAction,
  type InsertRideRouteInput,
  type LastLocationRecord,
  type MemberRole,
  type RideApiDeps,
  type RideEventAcknowledgementRecord,
  type RideEventRecord,
  type RideMemberRecord,
  type RideRecord,
  type RideRouteRecord,
} from "./handler.ts";
import type {
  FastestRouteSummary,
  LatLng,
  PlaceDetails,
  PlaceSearchBias,
  PlaceSuggestion,
  RouteCandidate,
  TravelMode,
} from "./route_helpers.ts";

type LocationCall = {
  rideId: string;
  memberId: string;
  latitude: number;
  longitude: number;
  speedMps: number | null;
  headingDeg: number | null;
  accuracyM: number | null;
  routeProgressM: number;
  navigationState: "onRoute" | "offRoute" | "rejoining" | "arrived";
  routeVersion: number;
  recordedAt: string;
};

class FakeRideApiDeps implements RideApiDeps {
  readonly nowIso = "2026-09-21T03:01:00.000Z";
  rejectTravelModeUpdate = false;
  rides = new Map<string, RideRecord>();
  membersByRide = new Map<string, RideMemberRecord[]>();
  routesByRide = new Map<string, RideRouteRecord[]>();
  private nextId = 1;
  atomicSelectCalls = 0;
  atomicStartCalls = 0;
  atomicEndCalls = 0;
  atomicLeaveCalls = 0;
  locationCalls: LocationCall[] = [];
  avatarCalls: Array<{ memberId: string; avatarPath: string | null }> = [];
  events: RideEventRecord[] = [];
  acknowledgements: RideEventAcknowledgementRecord[] = [];
  latestLocations: LastLocationRecord[] = [];
  latestLocationReads = 0;
  eventReads = 0;
  fastestRouteCalls: Array<{
    origin: LatLng;
    destination: LatLng;
    travelMode: TravelMode;
  }> = [];
  placeSearchCalls: Array<{
    input: string;
    sessionToken: string;
    bias?: PlaceSearchBias;
  }> = [];
  placeDetailsCalls: Array<{ placeId: string; sessionToken: string }> = [];

  private newId(prefix: string): string {
    return `${prefix}-${this.nextId++}`;
  }

  seedRide(overrides: Partial<RideRecord> = {}): RideRecord {
    const ride: RideRecord = {
      id: this.newId("ride"),
      code: "ABCD-1234",
      name: null,
      leaderUserId: "leader-1",
      status: "waiting",
      originPlaceId: "origin-place",
      originName: "Origin",
      originLat: 1,
      originLng: 2,
      destinationPlaceId: "dest-place",
      destinationName: "Destination",
      destinationLat: 3,
      destinationLng: 4,
      travelMode: "DRIVE",
      behindThresholdM: 800,
      activeRouteVersion: null,
      startedAt: null,
      endedAt: null,
      ...overrides,
    };
    this.rides.set(ride.id, ride);
    this.membersByRide.set(ride.id, []);
    this.routesByRide.set(ride.id, []);
    return ride;
  }

  seedMember(
    rideId: string,
    userId: string,
    role: MemberRole = "rider",
  ): RideMemberRecord {
    const member: RideMemberRecord = {
      id: this.newId("member"),
      rideId,
      userId,
      displayName: userId,
      role,
      joinedAt: new Date().toISOString(),
      avatarPath: null,
    } as RideMemberRecord;
    this.membersByRide.get(rideId)!.push(member);
    return member;
  }

  seedEvent(
    rideId: string,
    userId: string,
    overrides: Partial<RideEventRecord> = {},
  ): RideEventRecord {
    const member = this.membersByRide.get(rideId)!.find((candidate) =>
      candidate.userId === userId
    )!;
    const now = new Date().toISOString();
    const event: RideEventRecord = {
      id: this.newId("event"),
      rideId,
      memberId: member.id,
      type: "sos",
      status: "open",
      payload: { severity: "urgent" },
      latitude: null,
      longitude: null,
      accuracyM: null,
      routeProgressM: null,
      routeVersion: null,
      createdAt: now,
      updatedAt: now,
      acknowledgedAt: null,
      acknowledgedByMemberId: null,
      resolvedAt: null,
      resolvedByMemberId: null,
      ...overrides,
    };
    this.events.push(event);
    return event;
  }

  createRide(
    input: CreateRideInput,
  ): Promise<{ ride: RideRecord; member: RideMemberRecord }> {
    const ride = this.seedRide({
      code: this.newId("CODE"),
      leaderUserId: input.leaderUserId,
      name: input.name,
      originPlaceId: input.originPlaceId,
      originName: input.originName,
      originLat: input.originLat,
      originLng: input.originLng,
      destinationPlaceId: input.destinationPlaceId,
      destinationName: input.destinationName,
      destinationLat: input.destinationLat,
      destinationLng: input.destinationLng,
      travelMode: input.travelMode,
      behindThresholdM: input.behindThresholdM,
    });
    const member = this.seedMember(ride.id, input.leaderUserId, "leader");
    return Promise.resolve({ ride, member });
  }

  getRideByCode(code: string): Promise<RideRecord | null> {
    for (const ride of this.rides.values()) {
      if (ride.code === code) return Promise.resolve(ride);
    }
    return Promise.resolve(null);
  }

  getRideById(rideId: string): Promise<RideRecord | null> {
    return Promise.resolve(this.rides.get(rideId) ?? null);
  }

  setTravelMode(
    rideId: string,
    travelMode: TravelMode,
  ): Promise<RideRecord | null> {
    if (this.rejectTravelModeUpdate) return Promise.resolve(null);
    const ride = this.rides.get(rideId)!;
    const updated = {
      ...ride,
      travelMode,
      activeRouteVersion: null,
    };
    this.rides.set(rideId, updated);
    return Promise.resolve(updated);
  }

  getMember(rideId: string, userId: string): Promise<RideMemberRecord | null> {
    return Promise.resolve(
      this.membersByRide.get(rideId)?.find((m) => m.userId === userId) ?? null,
    );
  }

  addMember(
    rideId: string,
    userId: string,
    displayName: string,
    role: MemberRole,
  ): Promise<RideMemberRecord> {
    const member: RideMemberRecord = {
      id: this.newId("member"),
      rideId,
      userId,
      displayName,
      role,
      joinedAt: new Date().toISOString(),
      avatarPath: null,
    } as RideMemberRecord;
    this.membersByRide.get(rideId)!.push(member);
    return Promise.resolve(member);
  }

  listMembers(rideId: string): Promise<RideMemberRecord[]> {
    return Promise.resolve(this.membersByRide.get(rideId) ?? []);
  }

  listLatestLocations(rideId: string): Promise<LastLocationRecord[]> {
    this.latestLocationReads++;
    return Promise.resolve(
      this.latestLocations.filter((location) => location.rideId === rideId),
    );
  }

  listEvents(rideId: string): Promise<RideEventRecord[]> {
    return Promise.resolve(
      this.events.filter((event) => event.rideId === rideId),
    );
  }

  listEventAcknowledgements(
    rideId: string,
  ): Promise<RideEventAcknowledgementRecord[]> {
    const eventIds = new Set(
      this.events.filter((event) => event.rideId === rideId).map((event) =>
        event.id
      ),
    );
    return Promise.resolve(
      this.acknowledgements.filter((acknowledgement) =>
        eventIds.has(acknowledgement.eventId)
      ),
    );
  }

  upsertEventAcknowledgement(
    eventId: string,
    memberId: string,
    acknowledgedAt: string,
  ): Promise<RideEventAcknowledgementRecord> {
    const existing = this.acknowledgements.find((acknowledgement) =>
      acknowledgement.eventId === eventId &&
      acknowledgement.memberId === memberId
    );
    if (existing) return Promise.resolve(existing);
    const acknowledgement = { eventId, memberId, acknowledgedAt };
    this.acknowledgements.push(acknowledgement);
    return Promise.resolve(acknowledgement);
  }

  getEvent(rideId: string, eventId: string): Promise<RideEventRecord | null> {
    this.eventReads++;
    return Promise.resolve(
      this.events.find((event) =>
        event.rideId === rideId && event.id === eventId
      ) ?? null,
    );
  }

  createEvent(input: CreateRideEventInput): Promise<RideEventRecord> {
    const now = new Date().toISOString();
    const event: RideEventRecord = {
      ...input,
      status: "open",
      createdAt: now,
      updatedAt: now,
      acknowledgedAt: null,
      acknowledgedByMemberId: null,
      resolvedAt: null,
      resolvedByMemberId: null,
    };
    this.events.push(event);
    return Promise.resolve(event);
  }

  resolveEvent(eventId: string, memberId: string): Promise<RideEventRecord> {
    const event = this.events.find((candidate) => candidate.id === eventId)!;
    event.status = "resolved";
    event.resolvedAt = new Date().toISOString();
    event.resolvedByMemberId = memberId;
    event.updatedAt = event.resolvedAt;
    return Promise.resolve(event);
  }

  getActiveRoute(rideId: string): Promise<RideRouteRecord | null> {
    const ride = this.rides.get(rideId);
    if (!ride || ride.activeRouteVersion == null) return Promise.resolve(null);
    const route = this.routesByRide.get(rideId)?.find((r) =>
      r.version === ride.activeRouteVersion
    );
    return Promise.resolve(route ?? null);
  }

  getMaxRouteVersion(rideId: string): Promise<number> {
    const routes = this.routesByRide.get(rideId) ?? [];
    return Promise.resolve(
      routes.reduce((max, r) => Math.max(max, r.version), 0),
    );
  }

  insertRideRoute(input: InsertRideRouteInput): Promise<RideRouteRecord> {
    const route: RideRouteRecord = {
      id: this.newId("route"),
      createdAt: new Date().toISOString(),
      ...input,
    };
    this.routesByRide.get(input.rideId)!.push(route);
    return Promise.resolve(route);
  }

  async selectRoute(
    input: Omit<InsertRideRouteInput, "version">,
  ): Promise<RideRouteRecord> {
    this.atomicSelectCalls++;
    const version = (await this.getMaxRouteVersion(input.rideId)) + 1;
    const route = await this.insertRideRoute({ ...input, version });
    await this.setActiveRouteVersion(input.rideId, version);
    return route;
  }

  setActiveRouteVersion(rideId: string, version: number): Promise<void> {
    const ride = this.rides.get(rideId);
    if (ride) ride.activeRouteVersion = version;
    return Promise.resolve();
  }

  markRideActive(rideId: string): Promise<RideRecord> {
    const ride = this.rides.get(rideId)!;
    ride.status = "active";
    ride.startedAt = new Date().toISOString();
    return Promise.resolve(ride);
  }

  startRide(rideId: string, _userId: string): Promise<RideRecord> {
    this.atomicStartCalls++;
    return this.markRideActive(rideId);
  }

  endRide(rideId: string, _userId: string): Promise<RideRecord> {
    this.atomicEndCalls++;
    const ride = this.rides.get(rideId)!;
    ride.status = "ended";
    ride.endedAt = new Date().toISOString();
    return Promise.resolve(ride);
  }

  leaveRide(rideId: string, userId: string): Promise<void> {
    this.atomicLeaveCalls++;
    const members = this.membersByRide.get(rideId) ?? [];
    this.membersByRide.set(
      rideId,
      members.filter((member) => member.userId !== userId),
    );
    return Promise.resolve();
  }

  upsertLatestLocation(input: LocationCall): Promise<void> {
    this.locationCalls.push(input);
    return Promise.resolve();
  }

  setMemberAvatar(
    memberId: string,
    avatarPath: string | null,
  ): Promise<RideMemberRecord> {
    this.avatarCalls.push({ memberId, avatarPath });
    const member = [...this.membersByRide.values()].flat().find((entry) =>
      entry.id === memberId
    )!;
    return Promise.resolve({ ...member, avatarPath } as RideMemberRecord);
  }

  searchPlaces(
    input: string,
    sessionToken: string,
    bias?: PlaceSearchBias,
  ): Promise<PlaceSuggestion[]> {
    this.placeSearchCalls.push({ input, sessionToken, bias });
    return Promise.resolve([]);
  }

  getPlaceDetails(
    placeId: string,
    sessionToken: string,
  ): Promise<PlaceDetails> {
    this.placeDetailsCalls.push({ placeId, sessionToken });
    return Promise.resolve({ placeId, name: "Fake place", lat: 0, lng: 0 });
  }

  computeRouteCandidates(
    _origin: PlaceDetails,
    _destination: PlaceDetails,
    _travelMode: TravelMode,
  ): Promise<RouteCandidate[]> {
    return Promise.resolve([
      {
        routeToken: "token-1",
        encodedPolyline: "poly-1",
        distanceM: 1000,
        durationS: 600,
      },
      {
        routeToken: "token-2",
        encodedPolyline: "poly-2",
        distanceM: 1200,
        durationS: 500,
      },
    ]);
  }

  computeFastestRouteSummary(
    origin: LatLng,
    destination: LatLng,
    travelMode: TravelMode,
  ): Promise<FastestRouteSummary> {
    this.fastestRouteCalls.push({ origin, destination, travelMode });
    return Promise.resolve({ distanceM: 7400, durationS: 720 });
  }

  currentTimeIso(): string {
    return this.nowIso;
  }
}

Deno.test("place search forwards a valid soft bias and session token", async () => {
  const deps = new FakeRideApiDeps();
  const result = await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "place_search",
    input: "MG Road",
    sessionToken: "session-1",
    latitude: 12.9716,
    longitude: 77.5946,
  });

  assertEquals(result, { suggestions: [] });
  assertEquals(deps.placeSearchCalls, [{
    input: "MG Road",
    sessionToken: "session-1",
    bias: { latitude: 12.9716, longitude: 77.5946 },
  }]);
});

Deno.test("place search omits bias when both coordinates are absent", async () => {
  const deps = new FakeRideApiDeps();
  await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "place_search",
    input: "MG Road",
    sessionToken: "session-1",
  });

  assertEquals(deps.placeSearchCalls, [{
    input: "MG Road",
    sessionToken: "session-1",
    bias: undefined,
  }]);
});

for (
  const [name, latitude, longitude] of [
    ["latitude only", 12.9, undefined],
    ["longitude only", undefined, 77.6],
    ["non-numeric latitude", "12.9", 77.6],
    ["non-finite latitude", Number.NaN, 77.6],
    ["latitude too low", -90.1, 77.6],
    ["latitude too high", 90.1, 77.6],
    ["longitude too low", 12.9, -180.1],
    ["longitude too high", 12.9, 180.1],
  ] as const
) {
  Deno.test(`place search rejects ${name}`, async () => {
    const deps = new FakeRideApiDeps();
    const result = await handleRideApiAction(deps, { userId: "user-1" }, {
      action: "place_search",
      input: "MG Road",
      sessionToken: "session-1",
      latitude,
      longitude,
    });
    assertEquals(result, { error: "invalid_location_bias" });
    assertEquals(deps.placeSearchCalls, []);
  });
}

Deno.test("place details keeps the autocomplete session token", async () => {
  const deps = new FakeRideApiDeps();
  await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "place_details",
    placeId: "place-1",
    sessionToken: "session-1",
  });

  assertEquals(deps.placeDetailsCalls, [{
    placeId: "place-1",
    sessionToken: "session-1",
  }]);
});

const candidate = {
  routeToken: "token-1",
  encodedPolyline: "poly-1",
  distanceM: 1000,
  durationS: 600,
};

function locationPayload(
  rideId: string,
  overrides: Record<string, unknown> = {},
): Record<string, unknown> {
  return {
    action: "location",
    rideId,
    memberId: "forged-member-id",
    latitude: 12.9716,
    longitude: 77.5946,
    speedMps: 15.2,
    headingDeg: 90,
    accuracyM: 4,
    routeProgressM: 1200,
    navigationState: "onRoute",
    routeVersion: 2,
    recordedAt: new Date().toISOString(),
    ...overrides,
  };
}

Deno.test("location saves the authenticated member state", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 2 });
  const rider = deps.seedMember(ride.id, "rider-1");

  const result = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    locationPayload(ride.id),
  );

  assertEquals(result, { saved: true });
  assertEquals(deps.locationCalls[0].memberId, rider.id);
  assertEquals(deps.locationCalls[0].routeVersion, 2);
});

Deno.test("location rejects a caller who is not a ride member", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 2 });

  const result = await handleRideApiAction(
    deps,
    { userId: "stranger" },
    locationPayload(ride.id),
  );

  assertEquals(result, { error: "not_a_member" });
  assertEquals(deps.locationCalls, []);
});

for (
  const [name, overrides] of [
    ["latitude below -90", { latitude: -90.1 }],
    ["longitude above 180", { longitude: 180.1 }],
  ] as const
) {
  Deno.test(`location rejects ${name}`, async () => {
    const deps = new FakeRideApiDeps();
    const ride = deps.seedRide({ status: "active", activeRouteVersion: 2 });
    deps.seedMember(ride.id, "rider-1");

    const result = await handleRideApiAction(
      deps,
      { userId: "rider-1" },
      locationPayload(ride.id, overrides),
    );

    assertEquals(result, { error: "invalid_location" });
    assertEquals(deps.locationCalls, []);
  });
}

Deno.test("location rejects a timestamp more than 30 seconds in the future", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 2 });
  deps.seedMember(ride.id, "rider-1");

  const result = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    locationPayload(ride.id, {
      recordedAt: new Date(Date.now() + 31_000).toISOString(),
    }),
  );

  assertEquals(result, { error: "invalid_location" });
  assertEquals(deps.locationCalls, []);
});

Deno.test("location rejects a route version other than the active route version", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 2 });
  deps.seedMember(ride.id, "rider-1");

  const result = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    locationPayload(ride.id, { routeVersion: 1 }),
  );

  assertEquals(result, { error: "route_version_mismatch" });
  assertEquals(deps.locationCalls, []);
});

for (
  const [name, overrides] of [
    ["an unsupported navigation state", { navigationState: "paused" }],
    ["a non-finite speed", { speedMps: Number.NaN }],
    ["a non-finite heading", { headingDeg: Number.NaN }],
    ["a non-finite accuracy", { accuracyM: Number.NaN }],
  ] as const
) {
  Deno.test(`location rejects ${name}`, async () => {
    const deps = new FakeRideApiDeps();
    const ride = deps.seedRide({ status: "active", activeRouteVersion: 2 });
    deps.seedMember(ride.id, "rider-1");

    const result = await handleRideApiAction(
      deps,
      { userId: "rider-1" },
      locationPayload(ride.id, overrides),
    );

    assertEquals(result, { error: "invalid_location" });
  });
}

Deno.test("set_avatar accepts only the authenticated user avatar path", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  const rider = deps.seedMember(ride.id, "rider-1");

  const saved = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "set_avatar",
    rideId: ride.id,
    avatarPath: "rider-1/avatar.jpg",
  });
  const removed = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "set_avatar",
    rideId: ride.id,
    avatarPath: null,
  });

  assertEquals(saved.error, undefined);
  assertEquals(removed.error, undefined);
  assertEquals(deps.avatarCalls, [
    { memberId: rider.id, avatarPath: "rider-1/avatar.jpg" },
    { memberId: rider.id, avatarPath: null },
  ]);
});

Deno.test("set_avatar rejects a path outside the authenticated user avatar object", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "rider-1");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "set_avatar",
    rideId: ride.id,
    avatarPath: "other-user/avatar.jpg",
  });

  assertEquals(result, { error: "invalid_avatar_path" });
  assertEquals(deps.avatarCalls, []);
});

Deno.test("a member may request the current state", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "rider-1", "rider");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "state",
    rideId: ride.id,
  });

  assertEquals(result.error, undefined);
  assertEquals((result.ride as RideRecord).id, ride.id);
});

Deno.test("state rejects a caller who is not a ride member", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "stranger" }, {
    action: "state",
    rideId: ride.id,
  });

  assertEquals(result, { error: "not_a_member" });
});

Deno.test("state on an unknown ride id returns ride_not_found", async () => {
  const deps = new FakeRideApiDeps();
  const result = await handleRideApiAction(deps, { userId: "anyone" }, {
    action: "state",
    rideId: "missing",
  });
  assertEquals(result, { error: "ride_not_found" });
});

Deno.test("joining a waiting ride keeps ride.status waiting", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "waiting" });
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "join",
    code: ride.code,
    displayName: "Rider One",
  });

  assertEquals((result.ride as RideRecord).status, "waiting");
});

Deno.test("joining an active ride returns ride.status active for a late joiner", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 1 });
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "rider-late" }, {
    action: "join",
    code: ride.code,
    displayName: "Late Rider",
  });

  assertEquals((result.ride as RideRecord).status, "active");
});

Deno.test("joining without a display name for a new member fails", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "join",
    code: ride.code,
  });

  assertEquals(result, { error: "display_name_required" });
});

Deno.test("joining an unknown code returns ride_not_found", async () => {
  const deps = new FakeRideApiDeps();
  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "join",
    code: "NOPE-0000",
    displayName: "Rider",
  });
  assertEquals(result, { error: "ride_not_found" });
});

Deno.test("join normalizes lowercase codes with spaces", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ code: "ABCD-1234" });
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "join",
    code: "  abcd 1234  ",
    displayName: "Rider",
  });

  assertEquals((result.ride as RideRecord).id, ride.id);
});

Deno.test("create defaults an omitted travel mode to motorcycle", async () => {
  const deps = new FakeRideApiDeps();
  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "create",
    displayName: "Leader",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
  });

  assertEquals((result.ride as RideRecord).travelMode, "TWO_WHEELER");
});

for (
  const [name, overrides] of [
    ["blank origin name", { originName: "   " }],
    ["non-finite origin latitude", { originLat: Number.NaN }],
    ["out-of-range destination longitude", { destinationLng: 181 }],
    ["threshold below live constraint", { behindThresholdM: 99 }],
    ["threshold above live constraint", { behindThresholdM: 10001 }],
  ] as const
) {
  Deno.test(`create rejects ${name}`, async () => {
    const deps = new FakeRideApiDeps();
    const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
      action: "create",
      displayName: "Leader",
      originName: "Origin",
      originLat: 12.9,
      originLng: 77.6,
      destinationName: "Destination",
      destinationLat: 13,
      destinationLng: 77.7,
      behindThresholdM: 800,
      ...overrides,
    });

    assertEquals(result, { error: "invalid_ride_details" });
  });
}

Deno.test("only the leader may request route_options", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "rider-1", "rider");

  const asRider = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "route_options",
    rideId: ride.id,
  });
  assertEquals(asRider, { error: "leader_only" });

  const asLeader = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "route_options",
    rideId: ride.id,
  });
  assertEquals(Array.isArray(asLeader.candidates), true);
  assertEquals((asLeader.candidates as unknown[]).length, 2);
});

Deno.test("leader may change route mode only while the ride is waiting", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({
    status: "waiting",
    travelMode: "DRIVE",
    activeRouteVersion: 2,
  });
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "rider-1", "rider");

  const asRider = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "set_travel_mode",
    rideId: ride.id,
    travelMode: "TWO_WHEELER",
  });
  assertEquals(asRider, { error: "leader_only" });

  const asLeader = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "set_travel_mode",
    rideId: ride.id,
    travelMode: "TWO_WHEELER",
  });
  assertEquals((asLeader.ride as RideRecord).travelMode, "TWO_WHEELER");
  assertEquals((asLeader.ride as RideRecord).activeRouteVersion, null);

  deps.rejectTravelModeUpdate = true;
  deps.rides.set(ride.id, {
    ...(asLeader.ride as RideRecord),
    status: "waiting",
  });
  const startRace = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    {
      action: "set_travel_mode",
      rideId: ride.id,
      travelMode: "DRIVE",
    },
  );
  assertEquals(startRace, { error: "active_route_change_not_enabled" });
  deps.rejectTravelModeUpdate = false;

  deps.rides.set(ride.id, {
    ...(asLeader.ride as RideRecord),
    status: "active",
  });
  const whileActive = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    {
      action: "set_travel_mode",
      rideId: ride.id,
      travelMode: "DRIVE",
    },
  );
  assertEquals(whileActive, { error: "active_route_change_not_enabled" });
});

Deno.test("only the leader may select a route", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "rider-1", "rider");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
  });

  assertEquals(result, { error: "leader_only" });
});

Deno.test("select_route inserts version 1 when none exists", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
  });

  assertEquals((result.activeRoute as RideRouteRecord).version, 1);
  assertEquals(deps.rides.get(ride.id)!.activeRouteVersion, 1);
  assertEquals(deps.atomicSelectCalls, 1);
});

Deno.test("a later select_route creates max(version)+1", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");

  await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
  });
  const second = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate: { ...candidate, routeToken: "token-2" },
  });

  assertEquals((second.activeRoute as RideRouteRecord).version, 2);
  assertEquals(deps.rides.get(ride.id)!.activeRouteVersion, 2);
});

Deno.test("select_route is rejected once the ride is active", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 1 });
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
  });

  assertEquals(result, { error: "active_route_change_not_enabled" });
});

Deno.test("state returns activeRoute matching rides.active_route_version", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");

  await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
  });
  const state = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "state",
    rideId: ride.id,
  });

  assertEquals(
    (state.activeRoute as RideRouteRecord).version,
    deps.rides.get(ride.id)!.activeRouteVersion,
  );
});

Deno.test("start requires a selected route", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "start",
    rideId: ride.id,
  });

  assertEquals(result, { error: "route_required" });
});

Deno.test("leader can start a ride once a route is selected", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
  });

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "start",
    rideId: ride.id,
  });

  assertEquals((result.ride as RideRecord).status, "active");
  assertEquals(deps.atomicStartCalls, 1);
});

Deno.test("a rider may not start the ride", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "rider-1", "rider");
  await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
  });

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "start",
    rideId: ride.id,
  });

  assertEquals(result, { error: "leader_only" });
});

Deno.test("an active rider can leave and immediately loses membership", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "rider-1", "rider");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "leave",
    rideId: ride.id,
  });

  assertEquals(result, { left: true });
  assertEquals(deps.atomicLeaveCalls, 1);
  assertEquals(await deps.getMember(ride.id, "rider-1"), null);
});

Deno.test("the leader must end instead of leaving the ride", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "leave",
    rideId: ride.id,
  });

  assertEquals(result, { error: "leader_must_end" });
  assertEquals(deps.atomicLeaveCalls, 0);
});

Deno.test("only the leader may end a ride", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "rider-1", "rider");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "end",
    rideId: ride.id,
  });

  assertEquals(result, { error: "leader_only" });
});

Deno.test("ending a ride returns the ended ride and blocks later state reads", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "end",
    rideId: ride.id,
  });
  const laterState = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "state",
    rideId: ride.id,
  });

  assertEquals((result.ride as RideRecord).status, "ended");
  assertEquals(deps.atomicEndCalls, 1);
  assertEquals(laterState, { error: "ride_not_found" });
});

Deno.test("an active rider creates one idempotent open SOS", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  const member = deps.seedMember(ride.id, "rider-1", "rider");
  const eventId = "11111111-1111-4111-8111-111111111111";

  const first = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "create_event",
    rideId: ride.id,
    eventId,
    type: "sos",
    payload: { severity: "anything" },
  });
  const retry = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "create_event",
    rideId: ride.id,
    eventId,
    type: "sos",
  });

  assertEquals((first.event as RideEventRecord).memberId, member.id);
  assertEquals((first.event as RideEventRecord).payload, {
    severity: "urgent",
  });
  assertEquals(retry.event, first.event);
  assertEquals(deps.events.length, 1);
});

Deno.test("group message presets are normalized and custom text is bounded", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "rider-1", "rider");

  const preset = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "create_event",
    rideId: ride.id,
    eventId: "22222222-2222-4222-8222-222222222222",
    type: "groupMessage",
    payload: { presetCode: "break_5" },
  });
  const invalid = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "create_event",
    rideId: ride.id,
    eventId: "33333333-3333-4333-8333-333333333333",
    type: "groupMessage",
    payload: { text: "x".repeat(121) },
  });

  assertEquals((preset.event as RideEventRecord).type, "talk");
  assertEquals((preset.event as RideEventRecord).payload, {
    presetCode: "break_5",
    text: "Break — 5 minutes",
    category: "break",
  });
  assertEquals(invalid, { error: "invalid_message" });
});

Deno.test("another rider acknowledges SOS and only sender or leader resolves it", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "sender", "rider");
  const helper = deps.seedMember(ride.id, "helper", "rider");
  const eventId = "44444444-4444-4444-8444-444444444444";
  await handleRideApiAction(deps, { userId: "sender" }, {
    action: "create_event",
    rideId: ride.id,
    eventId,
    type: "sos",
  });

  const acknowledged = await handleRideApiAction(deps, { userId: "helper" }, {
    action: "acknowledge_event",
    rideId: ride.id,
    eventId,
    acknowledgedAt: "2026-09-21T03:00:00.000Z",
  });
  assertEquals((acknowledged.event as RideEventRecord).status, "open");
  assertEquals(
    (acknowledged.acknowledgement as RideEventAcknowledgementRecord).memberId,
    helper.id,
  );
  const forbidden = await handleRideApiAction(deps, { userId: "helper" }, {
    action: "resolve_event",
    rideId: ride.id,
    eventId,
  });
  const resolved = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "resolve_event",
    rideId: ride.id,
    eventId,
  });

  assertEquals(forbidden, { error: "event_resolve_forbidden" });
  assertEquals((resolved.event as RideEventRecord).status, "resolved");
});

Deno.test("SOS acknowledgements are independent and idempotent", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "sender", "rider");
  const helperA = deps.seedMember(ride.id, "helper-a", "rider");
  const helperB = deps.seedMember(ride.id, "helper-b", "rider");
  const event = deps.seedEvent(ride.id, "sender", {
    type: "sos",
    status: "open",
  });

  const first = await handleRideApiAction(deps, { userId: "helper-a" }, {
    action: "acknowledge_event",
    rideId: ride.id,
    eventId: event.id,
    acknowledgedAt: "2026-09-21T03:00:00.000Z",
  });
  const retry = await handleRideApiAction(deps, { userId: "helper-a" }, {
    action: "acknowledge_event",
    rideId: ride.id,
    eventId: event.id,
    acknowledgedAt: "2026-09-21T03:00:05.000Z",
  });
  await handleRideApiAction(deps, { userId: "helper-b" }, {
    action: "acknowledge_event",
    rideId: ride.id,
    eventId: event.id,
    acknowledgedAt: "2026-09-21T03:01:00.000Z",
  });

  assertEquals((first.event as RideEventRecord).status, "open");
  assertEquals(retry.acknowledgement, first.acknowledgement);
  assertEquals(
    deps.acknowledgements.map((acknowledgement) => acknowledgement.memberId)
      .sort(),
    [helperA.id, helperB.id].sort(),
  );
});

Deno.test("an SOS sender cannot acknowledge their own event", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "sender", "rider");
  const event = deps.seedEvent(ride.id, "sender");

  const result = await handleRideApiAction(deps, { userId: "sender" }, {
    action: "acknowledge_event",
    rideId: ride.id,
    eventId: event.id,
    acknowledgedAt: "2026-09-21T03:00:00.000Z",
  });

  assertEquals(result, { error: "cannot_acknowledge_own_sos" });
  assertEquals(deps.acknowledgements, []);
});

Deno.test("a resolved SOS returns the event without an acknowledgement", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "sender", "rider");
  deps.seedMember(ride.id, "helper", "rider");
  const event = deps.seedEvent(ride.id, "sender", { status: "resolved" });

  const result = await handleRideApiAction(deps, { userId: "helper" }, {
    action: "acknowledge_event",
    rideId: ride.id,
    eventId: event.id,
    acknowledgedAt: "2026-09-21T03:00:00.000Z",
  });

  assertEquals(result, { event });
  assertEquals(deps.acknowledgements, []);
});

Deno.test("a legacy acknowledged SOS accepts a per-rider acknowledgement", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "sender", "rider");
  const helper = deps.seedMember(ride.id, "helper", "rider");
  const event = deps.seedEvent(ride.id, "sender", { status: "acknowledged" });

  const result = await handleRideApiAction(deps, { userId: "helper" }, {
    action: "acknowledge_event",
    rideId: ride.id,
    eventId: event.id,
    acknowledgedAt: "2026-09-21T03:00:00.000Z",
  });

  assertEquals(result.event, event);
  assertEquals(result.acknowledgement, {
    eventId: event.id,
    memberId: helper.id,
    acknowledgedAt: "2026-09-21T03:00:00.000Z",
  });
});

Deno.test("ride state embeds acknowledgements with their events", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "sender", "rider");
  const helper = deps.seedMember(ride.id, "helper", "rider");
  const event = deps.seedEvent(ride.id, "sender");
  const acknowledgement = await deps.upsertEventAcknowledgement(
    event.id,
    helper.id,
    "2026-09-21T03:00:00.000Z",
  );

  const result = await handleRideApiAction(deps, { userId: "helper" }, {
    action: "state",
    rideId: ride.id,
  });

  assertEquals(result.events, [{
    ...event,
    acknowledgements: [acknowledgement],
  }]);
});

Deno.test("SOS acknowledgement timestamps must be parseable and current", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "sender", "rider");
  deps.seedMember(ride.id, "helper", "rider");
  const event = deps.seedEvent(ride.id, "sender");

  for (
    const acknowledgedAt of [
      undefined,
      "not-a-timestamp",
      new Date(Date.now() + 31_000).toISOString(),
    ]
  ) {
    const result = await handleRideApiAction(deps, { userId: "helper" }, {
      action: "acknowledge_event",
      rideId: ride.id,
      eventId: event.id,
      acknowledgedAt,
    });
    assertEquals(result, { error: "invalid_acknowledged_at" });
  }
  assertEquals(deps.acknowledgements, []);
});

function sosRouteScenario(
  rideOverrides: Partial<RideRecord> = {},
  eventOverrides: Partial<RideEventRecord> = {},
) {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", ...rideOverrides });
  const sender = deps.seedMember(ride.id, "sender", "rider");
  deps.seedMember(ride.id, "receiver", "rider");
  const sos = deps.seedEvent(ride.id, "sender", {
    latitude: 13.0,
    longitude: 77.6,
    createdAt: "2026-09-21T03:00:00.000Z",
    updatedAt: "2026-09-21T03:00:00.000Z",
    ...eventOverrides,
  });
  return { deps, ride, sender, sos };
}

function latestLocation(
  rideId: string,
  memberId: string,
  overrides: Partial<LastLocationRecord> = {},
): LastLocationRecord {
  return {
    rideId,
    memberId,
    latitude: 13.1,
    longitude: 77.7,
    speedMps: null,
    headingDeg: null,
    accuracyM: null,
    routeProgressM: null,
    navigationState: null,
    routeVersion: null,
    recordedAt: "2026-09-21T03:00:05.000Z",
    ...overrides,
  };
}

function sosRouteRequest(rideId: string, eventId: string) {
  return {
    action: "sos_route_summary",
    rideId,
    eventId,
    receiverLatitude: 12.90,
    receiverLongitude: 77.50,
    receiverRecordedAt: "2026-09-21T03:00:00.000Z",
  };
}

Deno.test("SOS route summary returns the fastest road route to a live SOS location", async () => {
  const { deps, ride, sender, sos } = sosRouteScenario({
    travelMode: "TWO_WHEELER",
  });
  deps.latestLocations.push(latestLocation(ride.id, sender.id));

  const result = await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(result.routeSummary, {
    eventId: sos.id,
    distanceM: 7400,
    durationS: 720,
    sosLocationRecordedAt: "2026-09-21T03:00:05.000Z",
    receiverLocationRecordedAt: "2026-09-21T03:00:00.000Z",
    calculatedAt: deps.nowIso,
  });
  assertEquals(deps.fastestRouteCalls, [{
    origin: { lat: 12.90, lng: 77.50 },
    destination: { lat: 13.1, lng: 77.7 },
    travelMode: "TWO_WHEELER",
  }]);
});

Deno.test("SOS route summary rejects a non-member before reading locations", async () => {
  const { deps, ride, sos } = sosRouteScenario();

  const result = await handleRideApiAction(
    deps,
    { userId: "unrelated" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(result, { error: "not_a_member" });
  assertEquals(deps.eventReads, 0);
  assertEquals(deps.latestLocationReads, 0);
});

Deno.test("SOS route summary rejects a non-SOS event", async () => {
  const { deps, ride, sos } = sosRouteScenario({}, { type: "talk" });

  const result = await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(result, { error: "event_not_found" });
});

Deno.test("SOS route summary rejects a resolved SOS event", async () => {
  const { deps, ride, sos } = sosRouteScenario({}, { status: "resolved" });

  const result = await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(result, { error: "sos_not_active" });
});

Deno.test("SOS route summary prefers a newer live SOS location", async () => {
  const { deps, ride, sender, sos } = sosRouteScenario();
  deps.latestLocations.push(latestLocation(ride.id, sender.id));

  await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(deps.fastestRouteCalls[0].destination, {
    lat: 13.1,
    lng: 77.7,
  });
});

Deno.test("SOS route summary falls back to the captured SOS location", async () => {
  const { deps, ride, sender, sos } = sosRouteScenario();
  deps.latestLocations.push(latestLocation(ride.id, sender.id, {
    recordedAt: "2026-09-21T02:59:59.000Z",
  }));

  const result = await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(deps.fastestRouteCalls[0].destination, {
    lat: 13.0,
    lng: 77.6,
  });
  assertEquals(
    (result.routeSummary as Record<string, unknown>).sosLocationRecordedAt,
    "2026-09-21T03:00:00.000Z",
  );
});

Deno.test("SOS route summary rejects an SOS without a destination location", async () => {
  const { deps, ride, sos } = sosRouteScenario({}, {
    latitude: null,
    longitude: null,
  });

  const result = await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(result, { error: "sos_location_unavailable" });
  assertEquals(deps.fastestRouteCalls, []);
});

Deno.test("SOS route summary rejects invalid receiver coordinates", async () => {
  const { deps, ride, sos } = sosRouteScenario();
  for (
    const coordinates of [
      { receiverLatitude: 91, receiverLongitude: 77.5 },
      { receiverLatitude: 12.9, receiverLongitude: 181 },
      { receiverLatitude: Number.NaN, receiverLongitude: 77.5 },
      { receiverLatitude: null, receiverLongitude: 77.5 },
    ]
  ) {
    const result = await handleRideApiAction(deps, { userId: "receiver" }, {
      ...sosRouteRequest(ride.id, sos.id),
      ...coordinates,
    });
    assertEquals(result, { error: "invalid_receiver_location" });
  }
  assertEquals(deps.fastestRouteCalls, []);
});

Deno.test("SOS route summary uses DRIVE and TWO_WHEELER ride modes", async () => {
  for (const travelMode of ["DRIVE", "TWO_WHEELER"] as const) {
    const { deps, ride, sos } = sosRouteScenario({ travelMode });

    await handleRideApiAction(
      deps,
      { userId: "receiver" },
      sosRouteRequest(ride.id, sos.id),
    );

    assertEquals(deps.fastestRouteCalls[0].travelMode, travelMode);
  }
});
