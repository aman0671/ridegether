import { assertEquals } from "jsr:@std/assert@1";
import {
  type ActiveRouteReplacementInput,
  type ActiveRouteReplacementRecord,
  type ClientOperationRecord,
  type ClientOperationType,
  computeEffectivePlan,
  type CreateOperationRecord,
  type CreateRideEventInput,
  type CreateRideInput,
  createSupabaseRideApiDeps,
  deriveWaypointEtasS,
  type EntitlementRecord,
  handleRideApiAction,
  type InsertRideRouteInput,
  type JoinOperationInput,
  type LastLocationRecord,
  type MemberRole,
  type RideApiDeps,
  RideApiError,
  type RideEventAcknowledgementRecord,
  type RideEventRecord,
  type RideMemberRecord,
  type RideRecord,
  type RideRouteProgressRecord,
  type RideRouteRecord,
  type RouteProposalApprovalInput,
  type RouteProposalInput,
  type RouteProposalRecord,
  type SosRouteSummary,
  type StartOperationInput,
  type UpdateRideDetailsInput,
  type UpdateRouteProgressInput,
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

Deno.test("production event query does not truncate active ride chat history", async () => {
  const source = await Deno.readTextFile(
    new URL("./handler.ts", import.meta.url),
  );
  const start = source.indexOf("async listEvents(rideId)");
  const end = source.indexOf("async listEventAcknowledgements", start);
  const listEventsSource = source.slice(start, end);
  assertEquals(start >= 0 && end > start, true);
  assertEquals(listEventsSource.includes(".limit("), false);
});

Deno.test("production route lookup uses the explicitly requested version", async () => {
  const calls: Array<[string, unknown]> = [];
  const query = {
    select() {
      return this;
    },
    eq(field: string, value: unknown) {
      calls.push([field, value]);
      return this;
    },
    maybeSingle() {
      return Promise.resolve({ data: null, error: null });
    },
  };
  const deps = createSupabaseRideApiDeps({
    from(table: string) {
      calls.push(["table", table]);
      return query;
    },
  }, "");

  assertEquals(await deps.getActiveRoute("ride-1", 3), null);
  assertEquals(calls, [
    ["table", "ride_routes"],
    ["ride_id", "ride-1"],
    ["version", 3],
  ]);
  calls.length = 0;
  assertEquals(await deps.getActiveRoute("ride-1", null), null);
  assertEquals(calls, []);
});

Deno.test("production route progress adapter binds every RPC argument", async () => {
  const calls: Array<{ name: string; args: Record<string, unknown> }> = [];
  const supabase = {
    rpc(name: string, args: Record<string, unknown>) {
      calls.push({ name, args });
      return Promise.resolve({
        data: {
          routeVersion: 3,
          nextStopIndex: 1,
          status: "waiting",
          arrivedMemberIds: ["member-1"],
        },
        error: null,
      });
    },
  };
  const deps = createSupabaseRideApiDeps(supabase, "");
  const input: UpdateRouteProgressInput = {
    rideId: "ride-1",
    userId: "user-1",
    routeVersion: 3,
    stopIndex: 1,
    action: "arrive",
    operationId: "123e4567-e89b-42d3-a456-426614174341",
    requestHash: "a".repeat(64),
  };

  assertEquals(await deps.getRouteProgress("ride-1", 3), {
    routeVersion: 3,
    nextStopIndex: 1,
    status: "waiting",
    arrivedMemberIds: ["member-1"],
  });
  assertEquals(await deps.updateRouteProgress(input), {
    routeVersion: 3,
    nextStopIndex: 1,
    status: "waiting",
    arrivedMemberIds: ["member-1"],
  });
  assertEquals(calls, [
    {
      name: "ride_api_v2_get_route_progress",
      args: { p_ride_id: "ride-1", p_route_version: 3 },
    },
    {
      name: "ride_api_v2_update_route_progress",
      args: {
        p_ride_id: "ride-1",
        p_user_id: "user-1",
        p_route_version: 3,
        p_stop_index: 1,
        p_action: "arrive",
        p_operation_id: input.operationId,
        p_request_hash: input.requestHash,
      },
    },
  ]);
});

Deno.test("production progress snapshot reads the actual ride row and sanitizes database errors", async () => {
  const calls: Array<[string, unknown]> = [];
  let data: Record<string, unknown> | null = {
    route_version: 2,
    next_stop_index: 1,
    status: "waiting",
  };
  let error: { message: string } | null = null;
  const query = {
    select(fields: string) {
      calls.push(["select", fields]);
      return this;
    },
    eq(field: string, value: unknown) {
      calls.push([field, value]);
      return this;
    },
    maybeSingle() {
      return Promise.resolve({ data, error });
    },
  };
  const deps = createSupabaseRideApiDeps({
    from(table: string) {
      calls.push(["table", table]);
      return query;
    },
  }, "");
  assertEquals(await deps.getRouteProgressSnapshot("ride-1"), {
    routeVersion: 2,
    nextStopIndex: 1,
    status: "waiting",
    arrivedMemberIds: [],
  });
  assertEquals(calls, [
    ["table", "ride_route_progress"],
    ["select", "route_version,next_stop_index,status"],
    ["ride_id", "ride-1"],
  ]);
  data = null;
  assertEquals(await deps.getRouteProgressSnapshot("ride-1"), null);
  error = { message: "sensitive database details" };
  try {
    await deps.getRouteProgressSnapshot("ride-1");
    throw new Error("expected query failure");
  } catch (caught) {
    assertEquals((caught as Error).message, "server_error");
  }
});

Deno.test("end ride SQL deletes the complete ride after queuing identities", async () => {
  const source = await Deno.readTextFile(
    new URL(
      "../../migrations/20260925000000_play_compliance_deletion.sql",
      import.meta.url,
    ),
  );
  const start = source.indexOf(
    "create function public.ride_api_v2_end_ride",
  );
  const end = source.indexOf(
    "create or replace function public.ride_api_v2_prepare_account_deletion",
    start,
  );
  const endRideSql = source.slice(start, end);

  assertEquals(start >= 0 && end > start, true);
  assertEquals(
    endRideSql.includes("insert into private.pending_identity_cleanup"),
    true,
  );
  assertEquals(endRideSql.includes("delete from public.rides"), true);
});

Deno.test("create operation SQL remains independent of ride deletion", async () => {
  const source = await Deno.readTextFile(
    new URL(
      "../../migrations/20260929000000_car_operation_idempotency.sql",
      import.meta.url,
    ),
  );
  const tableStart = source.indexOf(
    "create table if not exists private.ride_client_operations",
  );
  const tableEnd = source.indexOf(");", tableStart);
  const tableSql = source.slice(tableStart, tableEnd);

  assertEquals(tableStart >= 0 && tableEnd > tableStart, true);
  assertEquals(tableSql.includes("references public.rides"), false);
  assertEquals(tableSql.includes("result_ride_id uuid"), true);
  assertEquals(source.includes("expires_at"), true);
  assertEquals(source.includes("clear_deleted_account_operations"), true);
});

class FakeRideApiDeps implements RideApiDeps {
  routeCandidateProofSecret?: string;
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
  atomicDeleteAccountCalls = 0;
  cleanedRideIds: string[] = [];
  cleanupUserIds: string[] = [];
  cleanupResult: "complete" | "pending" = "complete";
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
  fastestRouteError: Error | null = null;
  placeSearchCalls: Array<{
    input: string;
    sessionToken: string;
    bias?: PlaceSearchBias;
  }> = [];
  placeDetailsCalls: Array<{ placeId: string; sessionToken: string }> = [];
  proposals = new Map<string, RouteProposalRecord>();
  alongRouteSearchCalls: Array<
    { input: string; encodedPolyline: string; origin: LatLng }
  > = [];
  routeCandidateCalls: Array<{
    origin: PlaceDetails;
    destination: PlaceDetails;
    travelMode: TravelMode;
    waypoints: PlaceDetails[];
  }> = [];
  routeLegDurationsS?: number[];
  rateLimitCalls: Array<
    {
      subject: string;
      action: string;
      scopeId: string | null;
      windowSeconds: number;
      maxCount: number;
    }
  > = [];
  forceRateLimited = new Set<string>();
  sosRouteSummaryCache = new Map<string, SosRouteSummary>();
  entitlements = new Map<string, EntitlementRecord>();
  entitlementReads = 0;
  createRideCalls = 0;
  createOperations = new Map<
    string,
    { requestHash: string; rideId: string; memberId: string }
  >();
  clientOperations = new Map<string, ClientOperationRecord>();
  routeReplacements = new Map<string, ActiveRouteReplacementRecord>();
  atomicRouteReplacementCalls = 0;
  lastReplacementInput?: ActiveRouteReplacementInput;
  routeProgress = new Map<string, RideRouteProgressRecord>();
  routeProgressOperations = new Map<
    string,
    { userId: string; requestHash: string; result: RideRouteProgressRecord }
  >();
  routeProgressArrivals = new Map<string, Set<string>>();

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
      leftAt: null,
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
  ): Promise<{
    ride: RideRecord;
    member: RideMemberRecord;
    activeRoute: RideRouteRecord | null;
  }> {
    const key = `${input.leaderUserId}:${input.operationId}`;
    const existing = this.createOperations.get(key);
    if (existing) {
      if (existing.requestHash !== input.requestHash) {
        throw new RideApiError("operation_id_conflict");
      }
      const ride = this.rides.get(existing.rideId);
      const member = this.membersByRide.get(existing.rideId)?.find(
        (candidate) => candidate.id === existing.memberId,
      );
      if (!ride || !member) {
        throw new RideApiError("operation_result_unavailable");
      }
      const activeRoute = this.routesByRide.get(ride.id)?.find((route) =>
        route.version === ride.activeRouteVersion
      ) ?? null;
      return Promise.resolve({ ride, member, activeRoute });
    }

    this.createRideCalls++;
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
    let activeRoute: RideRouteRecord | null = null;
    if (input.selectedRoute) {
      activeRoute = {
        id: this.newId("route"),
        rideId: ride.id,
        version: 1,
        ...input.selectedRoute,
        originPlaceId: ride.originPlaceId,
        originName: ride.originName,
        originLat: ride.originLat,
        originLng: ride.originLng,
        destinationPlaceId: ride.destinationPlaceId,
        destinationName: ride.destinationName,
        destinationLat: ride.destinationLat,
        destinationLng: ride.destinationLng,
        travelMode: ride.travelMode,
        createdBy: input.leaderUserId,
        createdAt: this.nowIso,
      };
      this.routesByRide.get(ride.id)!.push(activeRoute);
      this.routeProgress.set(ride.id, {
        routeVersion: 1,
        nextStopIndex: 0,
        status: "en_route",
        arrivedMemberIds: [],
      });
      ride.activeRouteVersion = 1;
    }
    this.createOperations.set(key, {
      requestHash: input.requestHash,
      rideId: ride.id,
      memberId: member.id,
    });
    return Promise.resolve({ ride, member, activeRoute });
  }

  getCreateOperation(
    userId: string,
    operationId: string,
  ): Promise<CreateOperationRecord | null> {
    const operation = this.createOperations.get(`${userId}:${operationId}`);
    if (!operation) return Promise.resolve(null);
    const ride = this.rides.get(operation.rideId) ?? null;
    const member = this.membersByRide.get(operation.rideId)?.find(
      (candidate) => candidate.id === operation.memberId,
    ) ?? null;
    return Promise.resolve({
      operationId,
      status: "succeeded",
      rideId: operation.rideId,
      memberId: operation.memberId,
      ride,
      member,
    });
  }

  getClientOperation(
    userId: string,
    operationId: string,
    operationType: ClientOperationType,
  ): Promise<ClientOperationRecord | null> {
    const operation = this.clientOperations.get(`${userId}:${operationId}`);
    if (!operation || operation.operationType !== operationType) {
      return Promise.resolve(null);
    }
    const ride = operation.rideId
      ? this.rides.get(operation.rideId) ?? null
      : null;
    const member = operation.rideId && operation.memberId
      ? this.membersByRide.get(operation.rideId)?.find((candidate) =>
        candidate.id === operation.memberId
      ) ?? null
      : null;
    return Promise.resolve({ ...operation, ride, member });
  }

  async joinWithOperation(input: JoinOperationInput): Promise<{
    ride: RideRecord;
    member: RideMemberRecord;
  }> {
    const key = `${input.userId}:${input.operationId}`;
    const existing = this.clientOperations.get(key);
    if (existing) {
      if (
        existing.operationType !== "join" ||
        existing.requestHash !== input.requestHash
      ) throw new RideApiError("operation_id_conflict");
      const ride = this.rides.get(existing.rideId!)!;
      const member = this.membersByRide.get(ride.id)!.find((candidate) =>
        candidate.id === existing.memberId
      )!;
      return { ride, member };
    }
    const ride = await this.getRideByCode(input.code);
    if (!ride || ride.status === "ended") {
      throw new RideApiError("ride_not_found");
    }
    const member = await this.getMember(ride.id, input.userId) ??
      await this.addMember(ride.id, input.userId, input.displayName, "rider");
    this.clientOperations.set(key, {
      operationId: input.operationId,
      operationType: "join",
      requestHash: input.requestHash,
      status: "succeeded",
      rideId: ride.id,
      memberId: member.id,
      errorCode: null,
      ride,
      member,
    });
    return { ride, member };
  }

  async startWithOperation(input: StartOperationInput): Promise<RideRecord> {
    const key = `${input.userId}:${input.operationId}`;
    const existing = this.clientOperations.get(key);
    if (existing) {
      if (
        existing.operationType !== "start" ||
        existing.requestHash !== input.requestHash
      ) throw new RideApiError("operation_id_conflict");
      return this.rides.get(existing.rideId!)!;
    }
    const ride = this.rides.get(input.rideId);
    if (!ride) throw new RideApiError("ride_not_found");
    if (ride.leaderUserId !== input.userId) {
      throw new RideApiError("leader_only");
    }
    if (ride.activeRouteVersion == null) {
      throw new RideApiError("route_required");
    }
    const result = await this.startRide(ride.id, input.userId);
    const member = await this.getMember(ride.id, input.userId);
    this.clientOperations.set(key, {
      operationId: input.operationId,
      operationType: "start",
      requestHash: input.requestHash,
      status: "succeeded",
      rideId: ride.id,
      memberId: member?.id ?? null,
      errorCode: null,
      ride: result,
      member,
    });
    return result;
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

  updateRideDetails(input: UpdateRideDetailsInput): Promise<RideRecord | null> {
    const ride = this.rides.get(input.rideId);
    if (!ride || ride.status !== "waiting") return Promise.resolve(null);

    const updated = {
      ...ride,
      originPlaceId: input.originPlaceId,
      originName: input.originName,
      originLat: input.originLat,
      originLng: input.originLng,
      destinationPlaceId: input.destinationPlaceId,
      destinationName: input.destinationName,
      destinationLat: input.destinationLat,
      destinationLng: input.destinationLng,
      activeRouteVersion: null,
    };

    this.rides.set(input.rideId, updated);
    return Promise.resolve(updated);
  }

  getMember(rideId: string, userId: string): Promise<RideMemberRecord | null> {
    return Promise.resolve(
      this.membersByRide.get(rideId)?.find((m) =>
        m.userId === userId && m.leftAt === null
      ) ?? null,
    );
  }

  addMember(
    rideId: string,
    userId: string,
    displayName: string,
    role: MemberRole,
  ): Promise<RideMemberRecord> {
    const existing = this.membersByRide.get(rideId)?.find((member) =>
      member.userId === userId
    );
    if (existing) {
      existing.displayName = displayName;
      existing.role = role;
      existing.leftAt = null;
      return Promise.resolve(existing);
    }
    const member: RideMemberRecord = {
      id: this.newId("member"),
      rideId,
      userId,
      displayName,
      role,
      joinedAt: new Date().toISOString(),
      avatarPath: null,
      leftAt: null,
    } as RideMemberRecord;
    this.membersByRide.get(rideId)!.push(member);
    return Promise.resolve(member);
  }

  listMembers(rideId: string): Promise<RideMemberRecord[]> {
    return Promise.resolve(
      (this.membersByRide.get(rideId) ?? []).filter((member) =>
        member.leftAt === null
      ),
    );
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

  getActiveRoute(
    rideId: string,
    version?: number | null,
  ): Promise<RideRouteRecord | null> {
    const selectedVersion = version === undefined
      ? this.rides.get(rideId)?.activeRouteVersion
      : version;
    if (selectedVersion == null) return Promise.resolve(null);
    const route = this.routesByRide.get(rideId)?.find((r) =>
      r.version === selectedVersion
    );
    return Promise.resolve(route ?? null);
  }

  getRouteProgress(
    rideId: string,
    routeVersion: number,
  ): Promise<RideRouteProgressRecord> {
    const stored = this.routeProgress.get(rideId);
    const progress = stored?.routeVersion === routeVersion ? stored : {
      routeVersion,
      nextStopIndex: 0,
      status: "en_route",
      arrivedMemberIds: [],
    } satisfies RideRouteProgressRecord;
    const arrivalKey = `${rideId}:${routeVersion}:${progress.nextStopIndex}`;
    const activeMembers = new Set(
      (this.membersByRide.get(rideId) ?? [])
        .filter((member) => member.leftAt == null)
        .map((member) => member.id),
    );
    const arrivedMemberIds = [
      ...(this.routeProgressArrivals.get(arrivalKey) ?? new Set<string>()),
    ].filter((memberId) => activeMembers.has(memberId));
    return Promise.resolve({ ...progress, arrivedMemberIds });
  }

  getRouteProgressSnapshot(
    rideId: string,
  ): Promise<RideRouteProgressRecord | null> {
    return Promise.resolve(this.routeProgress.get(rideId) ?? null);
  }

  async updateRouteProgress(
    input: UpdateRouteProgressInput,
  ): Promise<RideRouteProgressRecord> {
    const key = `${input.rideId}:${input.operationId}`;
    const existing = this.routeProgressOperations.get(key);
    if (existing) {
      if (
        existing.userId !== input.userId ||
        existing.requestHash !== input.requestHash
      ) throw new RideApiError("operation_id_conflict");
      return {
        ...existing.result,
        arrivedMemberIds: [...existing.result.arrivedMemberIds],
      };
    }

    const ride = this.rides.get(input.rideId);
    if (!ride || ride.status === "ended") {
      throw new RideApiError("ride_not_found");
    }
    const member = this.membersByRide.get(input.rideId)?.find((candidate) =>
      candidate.userId === input.userId && candidate.leftAt == null
    );
    if (!member) throw new RideApiError("not_a_member");
    if (ride.status !== "active") throw new RideApiError("ride_not_active");
    if (ride.activeRouteVersion !== input.routeVersion) {
      throw new RideApiError("route_version_mismatch");
    }
    const route = this.routesByRide.get(input.rideId)?.find((candidate) =>
      candidate.version === input.routeVersion
    );
    if (!route) throw new RideApiError("route_required");
    if (input.stopIndex >= (route.waypoints?.length ?? 0)) {
      throw new RideApiError("invalid_stop_index");
    }
    let progress = await this.getRouteProgress(
      input.rideId,
      input.routeVersion,
    );
    if (progress.nextStopIndex !== input.stopIndex) {
      throw new RideApiError("stop_index_mismatch");
    }
    const arrivalKey =
      `${input.rideId}:${input.routeVersion}:${input.stopIndex}`;
    if (input.action === "arrive") {
      const arrivals = this.routeProgressArrivals.get(arrivalKey) ??
        new Set<string>();
      arrivals.add(member.id);
      this.routeProgressArrivals.set(arrivalKey, arrivals);
      progress = {
        ...progress,
        status: "waiting",
        arrivedMemberIds: [...arrivals],
      };
    } else {
      if (member.role !== "leader" || ride.leaderUserId !== input.userId) {
        throw new RideApiError("leader_only");
      }
      if (input.action === "resume" && progress.status !== "waiting") {
        throw new RideApiError("stop_not_waiting");
      }
      if (input.action === "resume") {
        const activeMemberIds = this.membersByRide.get(input.rideId)!
          .filter((activeMember) => activeMember.leftAt == null)
          .map((activeMember) => activeMember.id);
        const arrivedMemberIds = this.routeProgressArrivals.get(arrivalKey) ??
          new Set<string>();
        if (
          activeMemberIds.some((memberId) => !arrivedMemberIds.has(memberId))
        ) {
          throw new RideApiError("group_not_ready");
        }
      }
      progress = {
        ...progress,
        nextStopIndex: progress.nextStopIndex + 1,
        status: "en_route",
        arrivedMemberIds: [],
      };
    }
    this.routeProgress.set(input.rideId, progress);
    this.routeProgressOperations.set(key, {
      userId: input.userId,
      requestHash: input.requestHash,
      result: { ...progress, arrivedMemberIds: [...progress.arrivedMemberIds] },
    });
    return progress;
  }

  getActiveRouteReplacement(
    rideId: string,
    operationId: string,
  ): Promise<ActiveRouteReplacementRecord | null> {
    return Promise.resolve(
      this.routeReplacements.get(`${rideId}:${operationId}`) ?? null,
    );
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
    this.routeProgress.set(input.rideId, {
      routeVersion: input.version,
      nextStopIndex: 0,
      status: "en_route",
      arrivedMemberIds: [],
    });
    return Promise.resolve(route);
  }

  async selectRoute(
    input: Omit<InsertRideRouteInput, "version">,
  ): Promise<RideRouteRecord> {
    this.atomicSelectCalls++;
    const version = (await this.getMaxRouteVersion(input.rideId)) + 1;
    const route = await this.insertRideRoute({
      ...input,
      version,
      waypoints: input.waypoints ?? [],
    });
    await this.setActiveRouteVersion(input.rideId, version);
    return route;
  }

  async replaceActiveRoute(
    input: ActiveRouteReplacementInput,
  ): Promise<RideRouteRecord> {
    const ride = this.rides.get(input.rideId);
    if (!ride || ride.status !== "active") {
      throw new RideApiError("ride_not_active");
    }
    if (ride.leaderUserId !== input.userId) {
      throw new RideApiError("leader_only");
    }
    if (ride.activeRouteVersion !== input.expectedRouteVersion) {
      throw new RideApiError("route_version_mismatch");
    }
    const progress = await this.getRouteProgressSnapshot(input.rideId);
    if (progress?.status === "waiting") throw new RideApiError("stop_waiting");
    const base = await this.getActiveRoute(
      input.rideId,
      input.expectedRouteVersion,
    );
    if (
      ((base?.waypoints?.length ?? 0) > 0 || input.waypoints.length > 0 ||
        input.expectedStopIndex !== undefined) &&
      (progress?.routeVersion !== input.expectedRouteVersion ||
        input.expectedStopIndex !== progress?.nextStopIndex)
    ) throw new RideApiError("stop_progress_changed");
    this.atomicRouteReplacementCalls++;
    this.lastReplacementInput = input;
    const route = await this.insertRideRoute({
      rideId: input.rideId,
      version: input.expectedRouteVersion + 1,
      routeToken: input.candidate.routeToken,
      encodedPolyline: input.candidate.encodedPolyline,
      distanceM: input.candidate.distanceM,
      durationS: input.candidate.durationS,
      originPlaceId: input.origin.placeId || null,
      originName: input.origin.name,
      originLat: input.origin.lat,
      originLng: input.origin.lng,
      destinationPlaceId: input.destination.placeId || null,
      destinationName: input.destination.name,
      destinationLat: input.destination.lat,
      destinationLng: input.destination.lng,
      travelMode: input.travelMode,
      createdBy: input.userId,
      waypoints: input.waypoints,
    });
    this.rides.set(input.rideId, {
      ...ride,
      activeRouteVersion: route.version,
      destinationPlaceId: route.destinationPlaceId,
      destinationName: route.destinationName,
      destinationLat: route.destinationLat,
      destinationLng: route.destinationLng,
    });
    this.routeReplacements.set(`${input.rideId}:${input.operationId}`, {
      route,
      createdBy: input.userId,
      requestHash: input.requestHash,
    });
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
    if (this.rides.get(rideId)?.status === "waiting") this.atomicStartCalls++;
    return this.markRideActive(rideId);
  }

  endRide(
    rideId: string,
    _userId: string,
  ): Promise<{ ride: RideRecord; cleanupUserIds: string[] }> {
    this.atomicEndCalls++;
    const ride = this.rides.get(rideId)!;
    const endedRide = {
      ...ride,
      status: "ended" as const,
      endedAt: new Date().toISOString(),
    };
    const cleanupUserIds = (this.membersByRide.get(rideId) ?? []).map((
      member,
    ) => member.userId);
    this.cleanedRideIds.push(rideId);
    this.rides.delete(rideId);
    this.membersByRide.delete(rideId);
    this.routesByRide.delete(rideId);
    this.events = this.events.filter((event) => event.rideId !== rideId);
    this.latestLocations = this.latestLocations.filter((location) =>
      location.rideId !== rideId
    );
    return Promise.resolve({ ride: endedRide, cleanupUserIds });
  }

  leaveRide(rideId: string, userId: string): Promise<void> {
    this.atomicLeaveCalls++;
    const member = this.membersByRide.get(rideId)?.find((candidate) =>
      candidate.userId === userId && candidate.leftAt === null
    );
    if (member) member.leftAt = new Date().toISOString();
    return Promise.resolve();
  }

  async deleteAccount(
    userId: string,
    endLedRides: boolean,
  ): Promise<{ cleanupUserIds: string[] }> {
    this.atomicDeleteAccountCalls++;
    const cleanupUserIds = [userId];
    const ledRide = [...this.rides.values()].find((ride) =>
      ride.leaderUserId === userId
    );
    if (ledRide && !endLedRides) {
      throw new Error("leader_must_end_before_account_delete");
    }
    if (ledRide) {
      const ended = await this.endRide(ledRide.id, userId);
      cleanupUserIds.push(...ended.cleanupUserIds);
    }
    for (const members of this.membersByRide.values()) {
      const member = members.find((candidate) => candidate.userId === userId);
      if (member) member.leftAt = new Date().toISOString();
    }
    return { cleanupUserIds: [...new Set(cleanupUserIds)] };
  }

  processPendingIdentityCleanup(
    userIds: string[],
  ): Promise<"complete" | "pending"> {
    this.cleanupUserIds.push(...userIds);
    return Promise.resolve(this.cleanupResult);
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

  searchPlacesAlongRoute(
    input: string,
    encodedPolyline: string,
    origin: LatLng,
  ): Promise<PlaceDetails[]> {
    this.alongRouteSearchCalls.push({ input, encodedPolyline, origin });
    return Promise.resolve([{
      placeId: "fuel-stop",
      name: "Fuel stop",
      lat: 12,
      lng: 77,
    }]);
  }

  proposeRoute(input: RouteProposalInput): Promise<RouteProposalRecord> {
    const existing = this.proposals.get(input.proposalId);
    if (existing) return Promise.resolve(existing);
    const member = this.membersByRide.get(input.rideId)!.find((value) =>
      value.userId === input.userId
    )!;
    const proposal: RouteProposalRecord = {
      proposalId: input.proposalId,
      rideId: input.rideId,
      proposerMemberId: member.id,
      proposerName: member.displayName,
      baseRouteVersion: input.expectedRouteVersion,
      kind: input.kind,
      place: { ...input.place, ...(input.stopPlan ?? {}) },
      status: "pending",
      createdAt: this.currentTimeIso(),
      expiresAt: new Date(Date.parse(this.currentTimeIso()) + 600000)
        .toISOString(),
      resolvedAt: null,
      resolutionReason: null,
      appliedRouteVersion: null,
    };
    this.proposals.set(input.proposalId, proposal);
    return Promise.resolve(proposal);
  }
  listRouteProposals(
    rideId: string,
    _userId: string,
  ): Promise<RouteProposalRecord[]> {
    return Promise.resolve(
      [...this.proposals.values()].filter((proposal) =>
        proposal.rideId === rideId
      ).slice(-20).reverse(),
    );
  }
  getRouteProposal(
    rideId: string,
    proposalId: string,
  ): Promise<RouteProposalRecord | null> {
    const proposal = this.proposals.get(proposalId);
    return Promise.resolve(proposal?.rideId === rideId ? proposal : null);
  }
  resolveRouteProposal(
    rideId: string,
    userId: string,
    proposalId: string,
    action: "reject" | "cancel",
  ): Promise<RouteProposalRecord> {
    const proposal = this.proposals.get(proposalId)!;
    const owner = this.membersByRide.get(rideId)!.find((member) =>
      member.id === proposal.proposerMemberId
    );
    if (action === "cancel" && owner?.userId !== userId) {
      throw new RideApiError("proposal_owner_only");
    }
    proposal.status = action === "cancel" ? "cancelled" : "rejected";
    return Promise.resolve(proposal);
  }
  async approveRouteProposal(
    input: RouteProposalApprovalInput,
  ): Promise<{ proposal: RouteProposalRecord; activeRoute: RideRouteRecord }> {
    const proposal = this.proposals.get(input.proposalId)!;
    if (proposal.status === "approved") {
      const existing = this.routeReplacements.get(
        `${input.rideId}:${input.operationId}`,
      );
      if (!existing || existing.requestHash !== input.requestHash) {
        throw new RideApiError("operation_id_conflict");
      }
      return {
        proposal,
        activeRoute: (await this.getActiveRoute(
          input.rideId,
          proposal.appliedRouteVersion,
        ))!,
      };
    }
    const activeRoute = await this.replaceActiveRoute(input);
    proposal.status = "approved";
    proposal.appliedRouteVersion = activeRoute.version;
    return { proposal, activeRoute };
  }

  getPlaceDetails(
    placeId: string,
    sessionToken: string,
  ): Promise<PlaceDetails> {
    this.placeDetailsCalls.push({ placeId, sessionToken });
    return Promise.resolve({ placeId, name: "Fake place", lat: 0, lng: 0 });
  }

  computeRouteCandidates(
    origin: PlaceDetails,
    destination: PlaceDetails,
    travelMode: TravelMode,
    waypoints: PlaceDetails[] = [],
  ): Promise<RouteCandidate[]> {
    this.routeCandidateCalls.push({
      origin,
      destination,
      travelMode,
      waypoints,
    });
    return Promise.resolve([
      {
        routeToken: "token-1",
        encodedPolyline: "poly-1",
        distanceM: 1000,
        durationS: 600,
        ...(this.routeLegDurationsS
          ? { legDurationsS: this.routeLegDurationsS }
          : {}),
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
    if (this.fastestRouteError) return Promise.reject(this.fastestRouteError);
    return Promise.resolve({ distanceM: 7400, durationS: 720 });
  }

  currentTimeIso(): string {
    return this.nowIso;
  }

  checkRateLimit(
    subject: string,
    action: string,
    scopeId: string | null,
    windowSeconds: number,
    maxCount: number,
  ): Promise<{ allowed: boolean; retryAfterSeconds: number }> {
    this.rateLimitCalls.push(
      { subject, action, scopeId, windowSeconds, maxCount },
    );
    const allowed = !this.forceRateLimited.has(action);
    return Promise.resolve({
      allowed,
      retryAfterSeconds: allowed ? 0 : windowSeconds,
    });
  }

  getCachedSosRouteSummary(
    eventId: string,
    memberId: string,
    _maxAgeSeconds: number,
  ): Promise<SosRouteSummary | null> {
    return Promise.resolve(
      this.sosRouteSummaryCache.get(`${eventId}:${memberId}`) ?? null,
    );
  }

  cacheSosRouteSummary(
    eventId: string,
    memberId: string,
    summary: SosRouteSummary,
  ): Promise<void> {
    this.sosRouteSummaryCache.set(`${eventId}:${memberId}`, summary);
    return Promise.resolve();
  }

  getOrCreateEntitlement(userId: string): Promise<EntitlementRecord> {
    this.entitlementReads++;
    let entitlement = this.entitlements.get(userId);
    if (!entitlement) {
      entitlement = {
        userId,
        plan: "free",
        trialStartedAt: null,
        trialExpiresAt: null,
        trialConsumed: false,
        entitlementSource: "none",
        entitlementValidUntil: null,
      };
      this.entitlements.set(userId, entitlement);
    }
    return Promise.resolve(entitlement);
  }
}

Deno.test("along-route search is versioned, member-only, bounded, and read-only", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 3 });
  deps.seedMember(ride.id, "rider-1");
  deps.getActiveRoute = () =>
    Promise.resolve({
      id: "route-3",
      rideId: ride.id,
      version: 3,
      routeToken: "private-token",
      encodedPolyline: "canonical-polyline",
      distanceM: 1000,
      durationS: 600,
      originPlaceId: null,
      originName: "Origin",
      originLat: 12,
      originLng: 77,
      destinationPlaceId: "dest",
      destinationName: "Destination",
      destinationLat: 13,
      destinationLng: 78,
      travelMode: "DRIVE",
      createdBy: "leader-1",
      createdAt: deps.currentTimeIso(),
    });
  const request = {
    action: "along_route_search",
    rideId: ride.id,
    expectedRouteVersion: 3,
    input: "fuel",
    originLat: 12,
    originLng: 77,
  };
  assertEquals(
    await handleRideApiAction(deps, { userId: "outsider" }, request),
    { error: "not_a_member" },
  );
  assertEquals(
    await handleRideApiAction(deps, { userId: "rider-1" }, {
      ...request,
      expectedRouteVersion: 2,
    }),
    { error: "route_version_mismatch" },
  );
  assertEquals(deps.alongRouteSearchCalls.length, 0);
  const result = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    request,
  );
  assertEquals(result, {
    baseRouteVersion: 3,
    places: [{ placeId: "fuel-stop", name: "Fuel stop", lat: 12, lng: 77 }],
  });
  assertEquals(deps.alongRouteSearchCalls, [{
    input: "fuel",
    encodedPolyline: "canonical-polyline",
    origin: { lat: 12, lng: 77 },
  }]);
  assertEquals(deps.atomicRouteReplacementCalls, 0);
  deps.forceRateLimited.add("along_route_search");
  const limited = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    request,
  );
  assertEquals(limited.error, "rate_limited");
  assertEquals(deps.alongRouteSearchCalls.length, 1);
});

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
    operationId: "123e4567-e89b-42d3-a456-426614174000",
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
      operationId: "123e4567-e89b-42d3-a456-426614174001",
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

Deno.test("waiting route confirmation rejects stale revisions and persists refreshed provider tokens", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ activeRouteVersion: 1 });
  deps.seedMember(ride.id, "leader-1", "leader");
  const request = {
    action: "select_route",
    rideId: ride.id,
    expectedRouteVersion: 1,
    candidate: {
      routeToken: "expired-client-token",
      encodedPolyline: "poly-1",
      distanceM: 1000,
      durationS: 999,
    },
  };
  const result = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    request,
  );
  assertEquals((result.activeRoute as RideRouteRecord).routeToken, "token-1");
  assertEquals((result.activeRoute as RideRouteRecord).durationS, 600);
  assertEquals(ride.status, "waiting");
  ride.activeRouteVersion = 2;
  const calls = deps.routeCandidateCalls.length;
  assertEquals(
    await handleRideApiAction(deps, { userId: "leader-1" }, request),
    { error: "route_version_mismatch" },
  );
  assertEquals(deps.routeCandidateCalls.length, calls);
});

Deno.test("proposal approval uses the stored target and replays without a second provider call", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 1 });
  deps.seedMember(ride.id, "leader-1", "leader");
  const rider = deps.seedMember(ride.id, "rider-1");
  deps.routesByRide.get(ride.id)!.push({
    id: "base",
    rideId: ride.id,
    version: 1,
    routeToken: "base",
    encodedPolyline: "base",
    distanceM: 1000,
    durationS: 600,
    originPlaceId: null,
    originName: "Origin",
    originLat: 0,
    originLng: 0,
    destinationPlaceId: "original",
    destinationName: "Original",
    destinationLat: 1,
    destinationLng: 1,
    travelMode: "DRIVE",
    createdBy: "leader-1",
    createdAt: deps.currentTimeIso(),
    waypoints: [],
  });
  const submitted = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "propose_route",
    rideId: ride.id,
    proposalId: "80000000-0000-4000-8000-000000000005",
    expectedRouteVersion: 1,
    kind: "destination",
    placeId: "new-place",
    sessionToken: "session-1",
    proposerUserId: "leader-1",
  });
  const proposal = submitted.proposal as RouteProposalRecord;
  assertEquals(proposal.proposerMemberId, rider.id);
  assertEquals(ride.activeRouteVersion, 1);
  const previewBody = {
    action: "preview_route_proposal",
    rideId: ride.id,
    proposalId: proposal.proposalId,
    originLat: 0,
    originLng: 0,
  };
  assertEquals(
    await handleRideApiAction(deps, { userId: "rider-1" }, previewBody),
    { error: "leader_only" },
  );
  const preview = await handleRideApiAction(deps, { userId: "leader-1" }, {
    ...previewBody,
    destinationPlaceId: "forged-target",
  });
  assertEquals((preview.destination as PlaceDetails).placeId, "new-place");
  const approval = {
    ...previewBody,
    action: "approve_route_proposal",
    candidate: (preview.candidates as RouteCandidate[])[0],
  };
  const applied = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    approval,
  );
  assertEquals((applied.proposal as RouteProposalRecord).status, "approved");
  assertEquals((applied.activeRoute as RideRouteRecord).routeToken, "token-1");
  const calls = deps.routeCandidateCalls.length;
  await handleRideApiAction(deps, { userId: "leader-1" }, approval);
  assertEquals(deps.routeCandidateCalls.length, calls);
  assertEquals(deps.atomicRouteReplacementCalls, 1);
  const detailsCalls = deps.placeDetailsCalls.length;
  const replayedSubmission = await handleRideApiAction(deps, {
    userId: "rider-1",
  }, {
    action: "propose_route",
    rideId: ride.id,
    proposalId: proposal.proposalId,
    expectedRouteVersion: 1,
    kind: "destination",
    placeId: "new-place",
    sessionToken: "session-1",
  });
  assertEquals(
    (replayedSubmission.proposal as RouteProposalRecord)?.status,
    "approved",
  );
  assertEquals(deps.placeDetailsCalls.length, detailsCalls);
});

Deno.test("route proposals reject outsiders before resolving a place", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 1 });
  const result = await handleRideApiAction(deps, { userId: "outsider" }, {
    action: "propose_route",
    rideId: ride.id,
    proposalId: "80000000-0000-4000-8000-000000000005",
    expectedRouteVersion: 1,
    kind: "destination",
    placeId: "new-place",
    sessionToken: "session-1",
  });
  assertEquals(result, { error: "not_a_member" });
  assertEquals(deps.placeDetailsCalls.length, 0);
});

Deno.test("along-route proposals preserve bounded plans and bind exact retries", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 1 });
  deps.seedMember(ride.id, "rider-1", "rider");
  const request = {
    action: "propose_route",
    rideId: ride.id,
    proposalId: "80000000-0000-4000-8000-000000000075",
    expectedRouteVersion: 1,
    kind: "along_route_stop",
    placeId: "fuel-stop",
    sessionToken: "places-session",
    stopPlan: { category: "fuel", dwellS: 300, notes: "Pump 2" },
  };
  const result = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    request,
  );
  assertEquals((result.proposal as RouteProposalRecord).place, {
    placeId: "fuel-stop",
    name: "Fake place",
    lat: 0,
    lng: 0,
    category: "fuel",
    dwellS: 300,
    notes: "Pump 2",
  });
  const retry = await handleRideApiAction(deps, { userId: "rider-1" }, request);
  assertEquals(
    (retry.proposal as RouteProposalRecord).proposalId,
    request.proposalId,
  );
  const changedPlan = await handleRideApiAction(deps, { userId: "rider-1" }, {
    ...request,
    stopPlan: { category: "rest", dwellS: 0, notes: "" },
  });
  assertEquals(changedPlan.error, "operation_id_conflict");
  for (
    const [index, stopPlan] of [
      { category: "sos", dwellS: 0, notes: "" },
      { category: "fuel", dwellS: -1, notes: "" },
      { category: "fuel", dwellS: 7201, notes: "" },
      { category: "fuel", dwellS: 0, notes: "x".repeat(161) },
      { category: "fuel", dwellS: 0, notes: "", latitude: 1 },
    ].entries()
  ) {
    const invalid = await handleRideApiAction(deps, { userId: "rider-1" }, {
      ...request,
      proposalId: `80000000-0000-4000-8000-${
        String(index + 77).padStart(12, "0")
      }`,
      stopPlan,
    });
    assertEquals(invalid.error, "invalid_proposal");
  }
});

Deno.test("destination proposal cannot carry planned-stop metadata", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 1 });
  deps.seedMember(ride.id, "rider-1", "rider");
  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "propose_route",
    rideId: ride.id,
    proposalId: "80000000-0000-4000-8000-000000000076",
    expectedRouteVersion: 1,
    kind: "destination",
    placeId: "new-place",
    sessionToken: "places-session",
    stopPlan: { category: "fuel", dwellS: 300, notes: "Pump 2" },
  });
  assertEquals(result.error, "invalid_proposal");
  assertEquals(deps.placeDetailsCalls.length, 0);
});

Deno.test("stop ETAs accumulate verified route legs and prior planned dwell", () => {
  const candidate: RouteCandidate = {
    routeToken: "verified",
    encodedPolyline: "encoded",
    distanceM: 10000,
    durationS: 900,
    legDurationsS: [120, 300, 480],
  };
  assertEquals(
    deriveWaypointEtasS([
      { placeId: "fuel", name: "Fuel", lat: 1, lng: 2, dwellS: 300 },
      { placeId: "rest", name: "Rest", lat: 2, lng: 3, dwellS: 0 },
    ], candidate),
    [120, 720],
  );
  assertEquals(
    deriveWaypointEtasS([
      { placeId: "fuel", name: "Fuel", lat: 1, lng: 2, dwellS: 0 },
      { placeId: "rest", name: "Rest", lat: 2, lng: 3, dwellS: 0 },
    ], {
      ...candidate,
      legDurationsS: [120],
    }),
    [null, null],
  );
});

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

const activeRoutePreviewInput = {
  action: "active_route_options",
  expectedRouteVersion: 3,
  originLat: 12,
  originLng: 77,
};

Deno.test("active_route_options previews the current or replacement destination without changing the ride", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({
    status: "active",
    activeRouteVersion: 3,
    travelMode: "TWO_WHEELER",
  });
  deps.seedMember(ride.id, "leader-1", "leader");
  const preview = (extra: Record<string, unknown>) =>
    handleRideApiAction(deps, { userId: "leader-1" }, {
      ...activeRoutePreviewInput,
      rideId: ride.id,
      ...extra,
    });

  const original = await preview({});
  const replacement = await preview({
    destinationPlaceId: "new-place",
    destinationSessionToken: "places-session",
  });

  assertEquals(original.baseRouteVersion, 3);
  assertEquals(replacement.baseRouteVersion, 3);
  assertEquals(replacement.candidates, original.candidates);
  assertEquals((original.candidates as unknown[]).length, 2);
  assertEquals(replacement.destination, {
    placeId: "new-place",
    name: "Fake place",
    lat: 0,
    lng: 0,
  });
  assertEquals(original.destination, {
    placeId: "dest-place",
    name: "Destination",
    lat: 3,
    lng: 4,
  });
  assertEquals(deps.placeDetailsCalls, [{
    placeId: "new-place",
    sessionToken: "places-session",
  }]);
  assertEquals(
    deps.routeCandidateCalls.map((call) => [
      call.origin.lat,
      call.origin.lng,
      call.destination.placeId,
      call.travelMode,
    ]),
    [
      [12, 77, "dest-place", "TWO_WHEELER"],
      [12, 77, "new-place", "TWO_WHEELER"],
    ],
  );
  assertEquals(deps.rides.get(ride.id)?.activeRouteVersion, 3);
  assertEquals(deps.rides.get(ride.id)?.destinationPlaceId, "dest-place");
  assertEquals(deps.atomicSelectCalls, 0);
});

Deno.test("active_route_options preserves ordered waypoints during route preview", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.routeCandidateProofSecret = btoa("a".repeat(32)).replaceAll("=", "");
  const waypoints = [
    { placeId: "fuel-stop", name: "Fuel stop", lat: 12.5, lng: 77.5 },
    { placeId: "rest-stop", name: "Rest stop", lat: 12.8, lng: 77.8 },
  ];

  const result = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    {
      ...activeRoutePreviewInput,
      rideId: ride.id,
      waypoints,
      expectedStopIndex: 0,
    },
  );

  assertEquals(result.waypoints, waypoints);
  assertEquals(deps.routeCandidateCalls.length, 1);
  assertEquals(deps.routeCandidateCalls[0].waypoints, waypoints);
});

Deno.test("active_route_options rejects unauthorized, stale, invalid, and throttled requests before provider calls", async () => {
  const deps = new FakeRideApiDeps();
  const activeRide = deps.seedRide({ status: "active", activeRouteVersion: 3 });
  const waitingRide = deps.seedRide();
  deps.seedMember(activeRide.id, "leader-1", "leader");
  deps.seedMember(activeRide.id, "rider-1");
  deps.seedMember(waitingRide.id, "leader-1", "leader");
  const preview = (userId: string, overrides: Record<string, unknown> = {}) =>
    handleRideApiAction(deps, { userId }, {
      ...activeRoutePreviewInput,
      rideId: activeRide.id,
      destinationPlaceId: "new-place",
      destinationSessionToken: "places-session",
      ...overrides,
    });

  assertEquals(await preview("rider-1"), { error: "leader_only" });
  assertEquals(await preview("leader-1", { rideId: waitingRide.id }), {
    error: "ride_not_active",
  });
  assertEquals(await preview("leader-1", { expectedRouteVersion: 2 }), {
    error: "route_version_mismatch",
  });
  assertEquals(await preview("leader-1", { originLat: null }), {
    error: "invalid_ride_details",
  });
  assertEquals(await preview("leader-1", { destinationSessionToken: "" }), {
    error: "place_required",
  });
  deps.forceRateLimited.add("route_options");
  assertEquals((await preview("leader-1")).error, "rate_limited");
  assertEquals(deps.placeDetailsCalls.length, 0);
  assertEquals(deps.routeCandidateCalls.length, 0);
});

const activeRouteReplacementInput = {
  action: "replace_active_route",
  rideId: "active-replace-ride",
  expectedRouteVersion: 3,
  operationId: "123e4567-e89b-42d3-a456-426614174321",
  originLat: 12,
  originLng: 77,
  candidate: {
    routeToken: "token-1",
    encodedPolyline: "poly-1",
    distanceM: 1000,
    durationS: 600,
  },
};

async function activeRouteReplacementFixture() {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({
    id: "active-replace-ride",
    status: "active",
    activeRouteVersion: 3,
  });
  deps.seedMember(ride.id, "leader-1", "leader");
  await deps.insertRideRoute({
    rideId: ride.id,
    version: 3,
    routeToken: "old-token",
    encodedPolyline: "old-polyline",
    distanceM: 2000,
    durationS: 700,
    originPlaceId: null,
    originName: "Original start",
    originLat: 10,
    originLng: 75,
    destinationPlaceId: ride.destinationPlaceId,
    destinationName: ride.destinationName,
    destinationLat: ride.destinationLat,
    destinationLng: ride.destinationLng,
    travelMode: ride.travelMode,
    createdBy: "leader-1",
  });
  return { deps, ride };
}

async function signedActiveRouteFixture() {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.routeCandidateProofSecret = btoa(String.fromCharCode(
    ...crypto.getRandomValues(new Uint8Array(32)),
  )).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  deps.routeLegDurationsS = [120, 300, 480];
  const waypoints = [
    {
      placeId: "fuel",
      name: "Fuel",
      lat: 1,
      lng: 2,
      stopType: "planned_stop",
      category: "fuel",
      dwellS: 300,
      notes: "Pump",
    },
    { placeId: "rest", name: "Rest", lat: 2, lng: 3 },
  ];
  const preview = await handleRideApiAction(deps, { userId: "leader-1" }, {
    ...activeRoutePreviewInput,
    rideId: ride.id,
    waypoints,
    expectedStopIndex: 0,
  });
  const candidate = (preview.candidates as Array<Record<string, unknown>>)[0];
  const request = {
    ...activeRouteReplacementInput,
    destination: preview.destination,
    waypoints,
    candidate,
  };
  return { deps, ride, request };
}

Deno.test("signed route preview accepts provider destination names with surrounding whitespace", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.routeCandidateProofSecret = btoa(String.fromCharCode(
    ...crypto.getRandomValues(new Uint8Array(32)),
  )).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  deps.getPlaceDetails = (placeId: string) =>
    Promise.resolve({ placeId, name: "  Destination  ", lat: 3, lng: 4 });
  const preview = await handleRideApiAction(deps, { userId: "leader-1" }, {
    ...activeRoutePreviewInput,
    rideId: ride.id,
    destinationPlaceId: "new-place",
    destinationSessionToken: "places-session",
  });
  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    ...activeRouteReplacementInput,
    destination: preview.destination,
    candidate: (preview.candidates as unknown[])[0],
  });
  assertEquals(result.replayed, false);
  assertEquals(
    (result.activeRoute as RideRouteRecord).destinationName,
    "Destination",
  );
});

Deno.test("signed active route accepts preview despite provider drift and replays after expiry", async () => {
  const { deps, request } = await signedActiveRouteFixture();
  const clientCandidate = { ...request.candidate };
  delete clientCandidate.legDurationsS;
  request.candidate = clientCandidate;
  let recomputations = 0;
  deps.computeRouteCandidates = () => {
    recomputations++;
    return Promise.resolve([{
      routeToken: "changed",
      encodedPolyline: "changed",
      distanceM: 2,
      durationS: 3,
    }]);
  };
  const execute = (body: Record<string, unknown>) =>
    handleRideApiAction(deps, { userId: "leader-1" }, body);
  const result = await execute(request);
  assertEquals(result.replayed, false);
  assertEquals(
    (result.activeRoute as RideRouteRecord).waypoints?.map((stop) => stop.etaS),
    [120, 720],
  );
  assertEquals(deps.atomicRouteReplacementCalls, 1);
  assertEquals(recomputations, 0);
  deps.currentTimeIso = () => "2026-09-21T03:07:00.000Z";
  deps.routeCandidateProofSecret = undefined;
  assertEquals((await execute(request)).replayed, true);
  assertEquals(
    (await execute({ ...request, originLat: 13 })).error,
    "operation_id_conflict",
  );
  assertEquals(
    (await execute({ ...request, originLat: 12.00000001 })).error,
    "operation_id_conflict",
  );
  assertEquals(
    (await execute({
      ...request,
      candidate: { ...request.candidate, candidateProof: "altered" },
    })).error,
    "operation_id_conflict",
  );
  assertEquals(deps.atomicRouteReplacementCalls, 1);
  assertEquals(recomputations, 0);
});

Deno.test("signed active route rejects tampering, cross-context reuse, expiry and missing key", async () => {
  const cases = [
    "routeToken",
    "encodedPolyline",
    "distanceM",
    "durationS",
    "legDurationsS",
    "proof",
    "payload",
    "origin",
    "destination",
    "waypoint-order",
    "waypoint-type",
    "waypoint-category",
    "waypoint-dwell",
    "waypoint-notes",
    "waypoint-eta",
    "mode",
    "user",
    "ride",
    "version",
    "expiry",
    "missing-key",
    "invalid-key",
    "null-proof",
  ];
  for (const testCase of cases) {
    const { deps, ride, request } = await signedActiveRouteFixture();
    const candidate = { ...request.candidate };
    const body: Record<string, unknown> = { ...request, candidate };
    let userId = "leader-1";
    switch (testCase) {
      case "routeToken":
        candidate.routeToken = "changed";
        break;
      case "encodedPolyline":
        candidate.encodedPolyline = "changed";
        break;
      case "distanceM":
        candidate.distanceM = 1001;
        break;
      case "durationS":
        candidate.durationS = 601;
        break;
      case "legDurationsS":
        candidate.legDurationsS = [121, 300, 480];
        break;
      case "proof": {
        const [payload, signature] = (candidate.candidateProof as string).split(
          ".",
        );
        candidate.candidateProof = `${payload}.${
          signature[0] === "A" ? "B" : "A"
        }${signature.slice(1)}`;
        break;
      }
      case "payload": {
        const [payload, signature] = (candidate.candidateProof as string).split(
          ".",
        );
        candidate.candidateProof = `${payload[0] === "A" ? "B" : "A"}${
          payload.slice(1)
        }.${signature}`;
        break;
      }
      case "origin":
        body.originLat = 12.1;
        break;
      case "destination":
        body.destination = { ...(request.destination as object), lat: 3.1 };
        break;
      case "waypoint-order":
        body.waypoints = [...request.waypoints].reverse();
        break;
      case "waypoint-type":
        body.waypoints = [{
          ...request.waypoints[0],
          stopType: "along_route_stop",
        }, request.waypoints[1]];
        break;
      case "waypoint-category":
        body.waypoints = [
          { ...request.waypoints[0], category: "food" },
          request.waypoints[1],
        ];
        break;
      case "waypoint-dwell":
        body.waypoints = [
          { ...request.waypoints[0], dwellS: 301 },
          request.waypoints[1],
        ];
        break;
      case "waypoint-notes":
        body.waypoints = [
          { ...request.waypoints[0], notes: "Changed" },
          request.waypoints[1],
        ];
        break;
      case "waypoint-eta":
        body.waypoints = [
          { ...request.waypoints[0], etaS: 1 },
          request.waypoints[1],
        ];
        break;
      case "mode":
        deps.rides.set(ride.id, { ...ride, travelMode: "TWO_WHEELER" });
        break;
      case "user":
        userId = "leader-2";
        deps.rides.set(ride.id, { ...ride, leaderUserId: userId });
        deps.seedMember(ride.id, userId, "leader");
        break;
      case "ride": {
        const other = deps.seedRide({
          id: "other-ride",
          status: "active",
          activeRouteVersion: 3,
        });
        deps.seedMember(other.id, "leader-1", "leader");
        body.rideId = other.id;
        break;
      }
      case "version":
        deps.rides.set(ride.id, { ...ride, activeRouteVersion: 4 });
        body.expectedRouteVersion = 4;
        break;
      case "expiry":
        deps.currentTimeIso = () => "2026-09-21T03:06:00.000Z";
        break;
      case "missing-key":
        deps.routeCandidateProofSecret = undefined;
        break;
      case "invalid-key":
        deps.routeCandidateProofSecret = "invalid";
        break;
      case "null-proof":
        candidate.candidateProof = null;
        break;
    }
    const result = await handleRideApiAction(deps, { userId }, body);
    assertEquals(result.error, "stop_progress_changed", testCase);
    assertEquals(deps.atomicRouteReplacementCalls, 0, testCase);
    assertEquals(deps.routeCandidateCalls.length, 1, testCase);
  }
});

Deno.test("stop-bearing route preview fails before provider calls without a valid proof key", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  for (const secret of [undefined, "invalid"]) {
    deps.routeCandidateProofSecret = secret;
    const preview = await handleRideApiAction(deps, { userId: "leader-1" }, {
      ...activeRoutePreviewInput,
      rideId: ride.id,
      expectedStopIndex: 0,
      waypoints: [{ placeId: "stop", name: "Stop", lat: 1, lng: 2 }],
    });
    assertEquals(preview.error, "route_proof_unavailable");
    assertEquals(deps.routeCandidateCalls.length, 0);
  }
});

Deno.test("active preview without a valid proof key preserves legacy verification", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  for (const secret of [undefined, "invalid"]) {
    deps.routeCandidateProofSecret = secret;
    const preview = await handleRideApiAction(deps, { userId: "leader-1" }, {
      ...activeRoutePreviewInput,
      rideId: ride.id,
    });
    assertEquals(
      Object.hasOwn((preview.candidates as object[])[0], "candidateProof"),
      false,
    );
  }
  const result = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    activeRouteReplacementInput,
  );
  assertEquals(result.replayed, false);
  assertEquals(deps.routeCandidateCalls.length, 3);
});

Deno.test("active preview validates stop progress before and after the provider", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.routeCandidateProofSecret = btoa(String.fromCharCode(
    ...crypto.getRandomValues(new Uint8Array(32)),
  )).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  const stop = { placeId: "fuel", name: "Fuel", lat: 1, lng: 2 };
  const preview = (extra: Record<string, unknown> = {}) =>
    handleRideApiAction(deps, { userId: "leader-1" }, {
      ...activeRoutePreviewInput,
      rideId: ride.id,
      waypoints: [stop],
      ...extra,
    });
  assertEquals((await preview()).error, "stop_progress_changed");
  assertEquals(
    (await preview({ expectedStopIndex: 1 })).error,
    "stop_progress_changed",
  );
  assertEquals(
    (await preview({ expectedStopIndex: 0.5 })).error,
    "stop_progress_changed",
  );
  deps.routeProgress.set(ride.id, {
    routeVersion: 3,
    nextStopIndex: 0,
    status: "waiting",
    arrivedMemberIds: [],
  });
  assertEquals((await preview({ expectedStopIndex: 0 })).error, "stop_waiting");
  assertEquals(deps.routeCandidateCalls.length, 0);

  deps.routeProgress.set(ride.id, {
    routeVersion: 3,
    nextStopIndex: 0,
    status: "en_route",
    arrivedMemberIds: [],
  });
  const compute = deps.computeRouteCandidates.bind(deps);
  deps.computeRouteCandidates = async (...args) => {
    const result = await compute(...args);
    deps.routeProgress.set(ride.id, {
      routeVersion: 3,
      nextStopIndex: 1,
      status: "en_route",
      arrivedMemberIds: [],
    });
    return result;
  };
  assertEquals(
    (await preview({ expectedStopIndex: 0 })).error,
    "stop_progress_changed",
  );

  Object.assign(deps, {
    getRouteProgressSnapshot: () => Promise.resolve(null),
  });
  assertEquals(
    (await preview({ expectedStopIndex: 0 })).error,
    "stop_progress_changed",
  );
  deps.routesByRide.get(ride.id)![0].waypoints = [stop];
  assertEquals(
    (await preview({ waypoints: [], expectedStopIndex: 0 })).error,
    "stop_progress_changed",
  );
});

Deno.test("direct previews reject missing and wrong-version progress without provider calls", async () => {
  for (const kind of ["missing", "wrong-version", "waiting"] as const) {
    const { deps, ride } = await activeRouteReplacementFixture();
    deps.routeCandidateProofSecret = btoa("a".repeat(32)).replaceAll("=", "");
    if (kind === "missing") {
      deps.routeProgress.delete(ride.id);
    } else {
      deps.routeProgress.set(ride.id, {
        routeVersion: 2,
        nextStopIndex: 0,
        status: kind === "waiting" ? "waiting" : "en_route",
        arrivedMemberIds: [],
      });
    }
    const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
      ...activeRoutePreviewInput,
      rideId: ride.id,
      expectedStopIndex: 0,
      waypoints: [{ placeId: "fuel", name: "Fuel", lat: 1, lng: 2 }],
      destinationPlaceId: "new-place",
      destinationSessionToken: "session",
    });
    assertEquals(
      result.error,
      kind === "waiting" ? "stop_waiting" : "stop_progress_changed",
      kind,
    );
    assertEquals(deps.placeDetailsCalls.length, 0, kind);
    assertEquals(deps.routeCandidateCalls.length, 0, kind);
  }
});

Deno.test("direct approval rejects missing and wrong-version progress without provider calls", async () => {
  for (const kind of ["missing", "wrong-version", "waiting"] as const) {
    const { deps, ride, request } = await signedActiveRouteFixture();
    if (kind === "missing") {
      deps.routeProgress.delete(ride.id);
    } else {
      deps.routeProgress.set(ride.id, {
        routeVersion: 2,
        nextStopIndex: 0,
        status: kind === "waiting" ? "waiting" : "en_route",
        arrivedMemberIds: [],
      });
    }
    const calls = deps.routeCandidateCalls.length;
    const result = await handleRideApiAction(
      deps,
      { userId: "leader-1" },
      request,
    );
    assertEquals(
      result.error,
      kind === "waiting" ? "stop_waiting" : "stop_progress_changed",
      kind,
    );
    assertEquals(deps.routeCandidateCalls.length, calls, kind);
    assertEquals(deps.atomicRouteReplacementCalls, 0, kind);
  }
});

Deno.test("fake route insert resets stored progress while the state RPC keeps its legacy fallback", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.routeProgress.delete(ride.id);
  assertEquals(await deps.getRouteProgressSnapshot(ride.id), null);
  assertEquals(await deps.getRouteProgress(ride.id, 3), {
    routeVersion: 3,
    nextStopIndex: 0,
    status: "en_route",
    arrivedMemberIds: [],
  });
  const route = deps.routesByRide.get(ride.id)![0];
  deps.routeProgress.set(ride.id, {
    routeVersion: 2,
    nextStopIndex: 1,
    status: "waiting",
    arrivedMemberIds: [],
  });
  await deps.insertRideRoute({ ...route, version: 4 });
  assertEquals(await deps.getRouteProgressSnapshot(ride.id), {
    routeVersion: 4,
    nextStopIndex: 0,
    status: "en_route",
    arrivedMemberIds: [],
  });
});

Deno.test("zero-stop direct preview and replacement work without a matching progress row", async () => {
  for (const kind of ["missing", "wrong-version"] as const) {
    const { deps, ride } = await activeRouteReplacementFixture();
    deps.routeCandidateProofSecret = btoa("a".repeat(32)).replaceAll("=", "");
    if (kind === "missing") {
      deps.routeProgress.delete(ride.id);
    } else {
      deps.routeProgress.set(ride.id, {
        routeVersion: 2,
        nextStopIndex: 1,
        status: "en_route",
        arrivedMemberIds: [],
      });
    }
    const preview = await handleRideApiAction(deps, { userId: "leader-1" }, {
      ...activeRoutePreviewInput,
      rideId: ride.id,
    });
    const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
      ...activeRouteReplacementInput,
      candidate: (preview.candidates as unknown[])[0],
    });
    assertEquals(result.replayed, false, kind);
    assertEquals(deps.lastReplacementInput?.expectedStopIndex, undefined, kind);
  }
});

function alterProofIndex(proof: string, index: number): string {
  const [encoded, signature] = proof.split(".");
  const payload = JSON.parse(
    atob(
      encoded.replaceAll("-", "+").replaceAll("_", "/") +
        "=".repeat((4 - encoded.length % 4) % 4),
    ),
  );
  payload.expectedStopIndex = index;
  return `${
    btoa(JSON.stringify(payload)).replaceAll("+", "-").replaceAll("/", "_")
      .replaceAll("=", "")
  }.${signature}`;
}

Deno.test("direct stop proof rejects unsigned indices and survives exact replay", async () => {
  const { deps, ride, request } = await signedActiveRouteFixture();
  const execute = (body: Record<string, unknown>) =>
    handleRideApiAction(deps, { userId: "leader-1" }, body);
  const candidate = request.candidate as Record<string, unknown>;
  assertEquals(
    (await execute({
      ...request,
      expectedStopIndex: 1,
      candidate: {
        ...candidate,
        candidateProof: alterProofIndex(candidate.candidateProof as string, 1),
      },
    })).error,
    "stop_progress_changed",
  );
  const unsigned = { ...candidate };
  delete unsigned.candidateProof;
  assertEquals(
    (await execute({ ...request, candidate: unsigned, expectedStopIndex: 0 }))
      .error,
    "stop_progress_changed",
  );
  deps.routeProgress.set(ride.id, {
    routeVersion: 3,
    nextStopIndex: 1,
    status: "en_route",
    arrivedMemberIds: [],
  });
  assertEquals(
    (await execute({ ...request, expectedStopIndex: 1 })).error,
    "stop_progress_changed",
  );
  deps.routeProgress.set(ride.id, {
    routeVersion: 3,
    nextStopIndex: 0,
    status: "en_route",
    arrivedMemberIds: [],
  });
  assertEquals(
    (await execute({ ...request, expectedStopIndex: 7 })).replayed,
    false,
  );
  assertEquals(deps.lastReplacementInput?.expectedStopIndex, 0);
  deps.routeProgress.delete(ride.id);
  deps.currentTimeIso = () => "2026-09-21T03:07:00.000Z";
  assertEquals((await execute(request)).replayed, true);
  assertEquals(
    (await handleRideApiAction(deps, { userId: "rider-1" }, request)).error,
    "leader_only",
  );
});

Deno.test("direct replacement carries the validated nonzero stop index", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.routeCandidateProofSecret = btoa(String.fromCharCode(
    ...crypto.getRandomValues(new Uint8Array(32)),
  )).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  deps.routesByRide.get(ride.id)![0].waypoints = [
    { placeId: "fuel", name: "Fuel", lat: 1, lng: 2 },
  ];
  deps.routeProgress.set(ride.id, {
    routeVersion: 3,
    nextStopIndex: 1,
    status: "en_route",
    arrivedMemberIds: [],
  });
  const preview = await handleRideApiAction(deps, { userId: "leader-1" }, {
    ...activeRoutePreviewInput,
    rideId: ride.id,
    waypoints: [],
    expectedStopIndex: 1,
  });
  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    ...activeRouteReplacementInput,
    waypoints: [],
    candidate: (preview.candidates as unknown[])[0],
    expectedStopIndex: 0,
  });
  assertEquals(result.replayed, false);
  assertEquals(deps.lastReplacementInput?.expectedStopIndex, 1);
});

async function signedProposalFixture() {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.routeCandidateProofSecret = btoa(String.fromCharCode(
    ...crypto.getRandomValues(new Uint8Array(32)),
  )).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  deps.seedMember(ride.id, "rider-1");
  deps.routesByRide.get(ride.id)![0].waypoints = [
    { placeId: "fuel", name: "Fuel", lat: 1, lng: 2 },
  ];
  const proposalId = "80000000-0000-4000-8000-000000000095";
  await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "propose_route",
    rideId: ride.id,
    proposalId,
    expectedRouteVersion: 3,
    kind: "destination",
    placeId: "new-place",
    sessionToken: "session",
  });
  const previewRequest = {
    action: "preview_route_proposal",
    rideId: ride.id,
    proposalId,
    originLat: 12,
    originLng: 77,
  };
  const preview = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    previewRequest,
  );
  const request = {
    ...previewRequest,
    action: "approve_route_proposal",
    candidate: (preview.candidates as Array<Record<string, unknown>>)[0],
  };
  return { deps, ride, request, previewRequest };
}

Deno.test("stop-bearing proposal preview fails before provider calls without a proof key", async () => {
  const { deps, previewRequest } = await signedProposalFixture();
  deps.routeCandidateProofSecret = undefined;
  const providerCalls = deps.routeCandidateCalls.length;
  const result = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    previewRequest,
  );
  assertEquals(result.error, "route_proof_unavailable");
  assertEquals(deps.routeCandidateCalls.length, providerCalls);
});

Deno.test("proposal previews and approvals reject missing or wrong-version progress without provider calls", async () => {
  for (const kind of ["missing", "wrong-version", "waiting"] as const) {
    const { deps, ride, request, previewRequest } =
      await signedProposalFixture();
    if (kind === "missing") {
      deps.routeProgress.delete(ride.id);
    } else {
      deps.routeProgress.set(ride.id, {
        routeVersion: 2,
        nextStopIndex: 0,
        status: kind === "waiting" ? "waiting" : "en_route",
        arrivedMemberIds: [],
      });
    }
    const calls = deps.routeCandidateCalls.length;
    const expected = kind === "waiting"
      ? "stop_waiting"
      : "stop_progress_changed";
    assertEquals(
      (await handleRideApiAction(deps, { userId: "leader-1" }, previewRequest))
        .error,
      expected,
      kind,
    );
    assertEquals(
      (await handleRideApiAction(deps, { userId: "leader-1" }, request)).error,
      expected,
      kind,
    );
    assertEquals(deps.routeCandidateCalls.length, calls, kind);
    assertEquals(deps.atomicRouteReplacementCalls, 0, kind);
  }
});

Deno.test("direct and proposal previews reject lost progress during route computation", async () => {
  for (const kind of ["missing", "wrong-version"] as const) {
    const { deps, ride, previewRequest } = await signedProposalFixture();
    const compute = deps.computeRouteCandidates.bind(deps);
    deps.computeRouteCandidates = async (...args) => {
      const candidates = await compute(...args);
      if (kind === "missing") {
        deps.routeProgress.delete(ride.id);
      } else {
        deps.routeProgress.set(ride.id, {
          routeVersion: 2,
          nextStopIndex: 0,
          status: "en_route",
          arrivedMemberIds: [],
        });
      }
      return candidates;
    };
    for (
      const request of [
        { ...activeRoutePreviewInput, rideId: ride.id, expectedStopIndex: 0 },
        previewRequest,
      ]
    ) {
      deps.routeProgress.set(ride.id, {
        routeVersion: 3,
        nextStopIndex: 0,
        status: "en_route",
        arrivedMemberIds: [],
      });
      const calls = deps.routeCandidateCalls.length;
      assertEquals(
        (await handleRideApiAction(deps, { userId: "leader-1" }, request))
          .error,
        "stop_progress_changed",
        kind,
      );
      assertEquals(deps.routeCandidateCalls.length, calls + 1, kind);
    }
  }
});

Deno.test("snapshot database errors are sanitized for direct and proposal previews", async () => {
  const { deps, ride, previewRequest } = await signedProposalFixture();
  const adapter = createSupabaseRideApiDeps({
    from() {
      return {
        select() {
          return this;
        },
        eq() {
          return this;
        },
        maybeSingle() {
          return Promise.resolve({
            data: null,
            error: { message: "sensitive database details" },
          });
        },
      };
    },
  }, "");
  deps.getRouteProgressSnapshot = adapter.getRouteProgressSnapshot;
  const calls = deps.routeCandidateCalls.length;
  for (
    const request of [
      { ...activeRoutePreviewInput, rideId: ride.id, expectedStopIndex: 0 },
      previewRequest,
    ]
  ) {
    assertEquals(
      await handleRideApiAction(deps, { userId: "leader-1" }, request),
      {
        error: "server_error",
      },
    );
  }
  assertEquals(deps.routeCandidateCalls.length, calls);
});

Deno.test("zero-stop proposal preview and approval work without a matching progress row", async () => {
  for (const kind of ["missing", "wrong-version"] as const) {
    const { deps, ride, previewRequest } = await signedProposalFixture();
    deps.routesByRide.get(ride.id)![0].waypoints = [];
    if (kind === "missing") {
      deps.routeProgress.delete(ride.id);
    } else {
      deps.routeProgress.set(ride.id, {
        routeVersion: 2,
        nextStopIndex: 1,
        status: "en_route",
        arrivedMemberIds: [],
      });
    }
    const preview = await handleRideApiAction(
      deps,
      { userId: "leader-1" },
      previewRequest,
    );
    const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
      ...previewRequest,
      action: "approve_route_proposal",
      candidate: (preview.candidates as unknown[])[0],
    });
    assertEquals(
      (result.proposal as RouteProposalRecord).status,
      "approved",
      kind,
    );
    assertEquals(deps.lastReplacementInput?.expectedStopIndex, undefined, kind);
  }
});

Deno.test("proposal proofs bind stop progress and preserve exact replay", async () => {
  const { deps, ride, request } = await signedProposalFixture();
  const execute = (body: Record<string, unknown>) =>
    handleRideApiAction(deps, { userId: "leader-1" }, body);
  const candidate = request.candidate;
  const otherProposalId = "80000000-0000-4000-8000-000000000096";
  deps.proposals.set(otherProposalId, {
    ...deps.proposals.get(request.proposalId)!,
    proposalId: otherProposalId,
  });
  assertEquals(
    (await execute({ ...request, proposalId: otherProposalId })).error,
    "stop_progress_changed",
  );
  assertEquals(
    (await execute({
      ...request,
      candidate: {
        ...candidate,
        candidateProof: alterProofIndex(candidate.candidateProof as string, 1),
      },
    })).error,
    "stop_progress_changed",
  );
  assertEquals(
    (await execute({ ...request, candidate: { ...candidate, durationS: 999 } }))
      .error,
    "stop_progress_changed",
  );
  const unsigned = { ...candidate };
  delete unsigned.candidateProof;
  assertEquals(
    (await execute({ ...request, candidate: unsigned, expectedStopIndex: 0 }))
      .error,
    "stop_progress_changed",
  );
  for (
    const [status, index, error] of [
      ["waiting", 0, "stop_waiting"],
      ["en_route", 1, "stop_progress_changed"],
    ] as const
  ) {
    deps.routeProgress.set(ride.id, {
      routeVersion: 3,
      nextStopIndex: index,
      status,
      arrivedMemberIds: [],
    });
    assertEquals((await execute(request)).error, error);
  }
  deps.routeProgress.set(ride.id, {
    routeVersion: 3,
    nextStopIndex: 0,
    status: "en_route",
    arrivedMemberIds: [],
  });
  deps.computeRouteCandidates = () => Promise.resolve([]);
  assertEquals(
    ((await execute({ ...request, expectedStopIndex: 8 }))
      .proposal as RouteProposalRecord).status,
    "approved",
  );
  assertEquals(deps.lastReplacementInput?.expectedStopIndex, 0);
  deps.routeProgress.delete(ride.id);
  deps.currentTimeIso = () => "2026-09-21T03:07:00.000Z";
  assertEquals(
    ((await execute(request)).proposal as RouteProposalRecord).status,
    "approved",
  );
  assertEquals(
    (await handleRideApiAction(deps, { userId: "rider-1" }, request)).error,
    "leader_only",
  );
  assertEquals(
    (await execute({
      ...request,
      candidate: { ...candidate, candidateProof: "forged" },
    })).error,
    "operation_id_conflict",
  );
});

Deno.test("proposal preview and SQL approval reject progress races", async () => {
  for (const status of ["waiting", "en_route"] as const) {
    const { deps, ride, request, previewRequest } =
      await signedProposalFixture();
    const nextStopIndex = status === "waiting" ? 0 : 1;
    const expected = status === "waiting"
      ? "stop_waiting"
      : "stop_progress_changed";
    const compute = deps.computeRouteCandidates.bind(deps);
    deps.computeRouteCandidates = async (...args) => {
      const result = await compute(...args);
      deps.routeProgress.set(ride.id, {
        routeVersion: 3,
        nextStopIndex,
        status,
        arrivedMemberIds: [],
      });
      return result;
    };
    assertEquals(
      (await handleRideApiAction(deps, { userId: "leader-1" }, previewRequest))
        .error,
      expected,
    );
    deps.routeProgress.set(ride.id, {
      routeVersion: 3,
      nextStopIndex: 0,
      status: "en_route",
      arrivedMemberIds: [],
    });
    const approve = deps.approveRouteProposal.bind(deps);
    deps.approveRouteProposal = (input) => {
      deps.routeProgress.set(ride.id, {
        routeVersion: 3,
        nextStopIndex,
        status,
        arrivedMemberIds: [],
      });
      return approve(input);
    };
    assertEquals(
      (await handleRideApiAction(deps, { userId: "leader-1" }, request)).error,
      expected,
    );
  }
});

Deno.test("replacement and proposal adapters bind signed stop index and sanitize errors", async () => {
  const calls: Array<{ name: string; args: Record<string, unknown> }> = [];
  let message = "database details: stop_waiting private data";
  const deps = createSupabaseRideApiDeps({
    rpc(name: string, args: Record<string, unknown>) {
      calls.push({ name, args });
      const result = Promise.resolve({ data: null, error: { message } });
      return Object.assign(result, { single: () => result });
    },
  }, "");
  const input: RouteProposalApprovalInput = {
    rideId: "ride",
    userId: "user",
    proposalId: "proposal",
    operationId: "operation",
    expectedRouteVersion: 3,
    expectedStopIndex: 2,
    requestHash: "hash",
    origin: { placeId: "", name: "Origin", lat: 1, lng: 2 },
    destination: { placeId: "dest", name: "Destination", lat: 3, lng: 4 },
    travelMode: "DRIVE",
    waypoints: [],
    candidate: {
      routeToken: "token",
      encodedPolyline: "poly",
      distanceM: 1,
      durationS: 2,
    },
  };
  for (const operation of ["direct", "proposal"] as const) {
    for (const code of ["stop_waiting", "stop_progress_changed"]) {
      message = `database details: ${code} private data`;
      let actual = "";
      try {
        if (operation === "direct") await deps.replaceActiveRoute(input);
        else await deps.approveRouteProposal(input);
      } catch (error) {
        actual = error instanceof RideApiError ? error.code : "unexpected";
      }
      assertEquals(actual, code);
      assertEquals(
        (calls.at(-1)!.args.p_route as Record<string, unknown>)
          .expectedStopIndex,
        2,
      );
    }
  }
  for (
    const code of [
      "route_version_mismatch",
      "leader_only",
      "not_a_member",
      "ride_not_active",
      "operation_id_conflict",
    ]
  ) {
    message = `database details: ${code} private data`;
    let actual = "";
    try {
      await deps.replaceActiveRoute(input);
    } catch (error) {
      actual = error instanceof RideApiError ? error.code : "unexpected";
    }
    assertEquals(actual, code);
  }
  const { expectedStopIndex: _ignored, ...legacy } = input;
  await deps.replaceActiveRoute(legacy).catch(() => {});
  assertEquals(
    Object.hasOwn(calls.at(-1)!.args.p_route as object, "expectedStopIndex"),
    false,
  );
});

Deno.test("active route proof normalizes default waypoint metadata and legacy drift still fails", async () => {
  const { deps, request } = await signedActiveRouteFixture();
  const defaultStop = {
    ...request.waypoints[1],
    stopType: "planned_stop",
    category: "other",
    dwellS: 0,
    notes: "",
  };
  const normalized = await handleRideApiAction(deps, { userId: "leader-1" }, {
    ...request,
    waypoints: [request.waypoints[0], defaultStop],
  });
  assertEquals(normalized.replayed, false);

  const legacy = await activeRouteReplacementFixture();
  legacy.deps.computeRouteCandidates = () =>
    Promise.resolve([{
      routeToken: "changed",
      encodedPolyline: "changed",
      distanceM: 2,
      durationS: 3,
    }]);
  const rejected = await handleRideApiAction(legacy.deps, {
    userId: "leader-1",
  }, activeRouteReplacementInput);
  assertEquals(rejected.error, "route_candidate_required");
  assertEquals(legacy.deps.atomicRouteReplacementCalls, 0);
});

Deno.test("replace_active_route verifies the candidate and replays without provider calls", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  const execute = (extra: Record<string, unknown> = {}) =>
    handleRideApiAction(
      deps,
      { userId: "leader-1" },
      { ...activeRouteReplacementInput, ...extra },
    );

  const first = await execute();
  assertEquals(first.replayed, false);
  assertEquals((first.activeRoute as RideRouteRecord).version, 4);
  assertEquals(deps.atomicRouteReplacementCalls, 1);
  assertEquals(deps.routeCandidateCalls.length, 1);
  assertEquals(deps.rides.get(ride.id)?.activeRouteVersion, 4);
  assertEquals(deps.rides.get(ride.id)?.destinationName, "Destination");

  const replay = await execute();
  assertEquals(replay.replayed, true);
  assertEquals((replay.activeRoute as RideRouteRecord).version, 4);
  assertEquals(deps.atomicRouteReplacementCalls, 1);
  assertEquals(deps.routeCandidateCalls.length, 1);

  const conflict = await execute({
    candidate: {
      routeToken: "token-2",
      encodedPolyline: "poly-2",
      distanceM: 1200,
      durationS: 500,
    },
  });
  assertEquals(conflict, { error: "operation_id_conflict" });
  assertEquals(deps.routeCandidateCalls.length, 1);
});

Deno.test("replace_active_route refreshes stop ETAs from verified traffic legs", async () => {
  const { deps, request } = await signedActiveRouteFixture();
  const result = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    request,
  );
  const route = result.activeRoute as RideRouteRecord;
  assertEquals(route.waypoints?.map((stop) => stop.etaS), [120, 720]);
});

Deno.test("route replacement replay retains its original base after another route change", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  const routes = deps.routesByRide.get(ride.id)!;
  routes[0] = { ...routes[0], destinationPlaceId: null };
  deps.rides.set(ride.id, {
    ...deps.rides.get(ride.id)!,
    destinationPlaceId: null,
  });
  const execute = () =>
    handleRideApiAction(
      deps,
      { userId: "leader-1" },
      activeRouteReplacementInput,
    );

  const first = await execute();
  const current = deps.rides.get(ride.id)!;
  const changedRoute = {
    ...(first.activeRoute as RideRouteRecord),
    version: 5,
    destinationName: "Another destination",
    destinationLat: 8,
    destinationLng: 9,
    waypoints: [{ placeId: "new-stop", name: "New stop", lat: 6, lng: 7 }],
  };
  deps.routesByRide.get(ride.id)!.push(changedRoute);
  deps.rides.set(ride.id, {
    ...current,
    activeRouteVersion: 5,
    destinationPlaceId: "another-place",
    destinationName: changedRoute.destinationName,
    destinationLat: changedRoute.destinationLat,
    destinationLng: changedRoute.destinationLng,
  });

  const replay = await execute();
  assertEquals(replay.replayed, true);
  assertEquals((replay.activeRoute as RideRouteRecord).version, 4);
  assertEquals(deps.atomicRouteReplacementCalls, 1);
  assertEquals(deps.routeCandidateCalls.length, 1);
});

Deno.test("active route preview uses waypoints from its stated base version", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.routeCandidateProofSecret = btoa("a".repeat(32)).replaceAll("=", "");
  const routes = deps.routesByRide.get(ride.id)!;
  const oldStops = [{ placeId: "old-stop", name: "Old stop", lat: 6, lng: 7 }];
  const newStops = [{ placeId: "new-stop", name: "New stop", lat: 8, lng: 9 }];
  routes[0] = { ...routes[0], waypoints: oldStops };
  routes.push({ ...routes[0], version: 4, waypoints: newStops });
  deps.getActiveRoute = (rideId: string, version?: number | null) => {
    deps.rides.set(rideId, {
      ...deps.rides.get(rideId)!,
      activeRouteVersion: 4,
    });
    const selectedVersion = version === undefined ? 4 : version;
    return Promise.resolve(
      deps.routesByRide.get(rideId)?.find((route) =>
        route.version === selectedVersion
      ) ?? null,
    );
  };

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    ...activeRoutePreviewInput,
    rideId: ride.id,
    expectedStopIndex: 0,
  });

  assertEquals(result.error, "route_version_mismatch");
  assertEquals(deps.routeCandidateCalls[0].waypoints, oldStops);
});

Deno.test("replace_active_route rejects stale, unauthorized, and forged requests before write", async () => {
  const { deps, ride } = await activeRouteReplacementFixture();
  deps.seedMember(ride.id, "rider-1", "rider");
  const execute = (userId: string, extra: Record<string, unknown> = {}) =>
    handleRideApiAction(
      deps,
      { userId },
      { ...activeRouteReplacementInput, ...extra },
    );

  assertEquals(await execute("rider-1"), { error: "leader_only" });
  assertEquals(
    await execute("leader-1", { expectedRouteVersion: 2 }),
    { error: "route_version_mismatch" },
  );
  assertEquals(
    await execute("leader-1", {
      candidate: {
        ...activeRouteReplacementInput.candidate,
        routeToken: "forged",
      },
    }),
    { error: "route_candidate_required" },
  );
  assertEquals(deps.atomicRouteReplacementCalls, 0);
  assertEquals(deps.rides.get(ride.id)?.activeRouteVersion, 3);
});

Deno.test("create rejects a missing or invalid operation id", async () => {
  for (const operationId of [undefined, "not-a-uuid"]) {
    const deps = new FakeRideApiDeps();
    const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
      action: "create",
      operationId,
      displayName: "Leader",
      originName: "Origin",
      originLat: 12.9,
      originLng: 77.6,
      destinationName: "Destination",
      destinationLat: 13,
      destinationLng: 77.7,
    });

    assertEquals(result, { error: "invalid_operation_id" });
    assertEquals(deps.createRideCalls, 0);
  }
});

Deno.test("create replay returns one result without creating twice", async () => {
  const deps = new FakeRideApiDeps();
  const request = {
    action: "create",
    operationId: "123e4567-e89b-42d3-a456-426614174010",
    displayName: "Leader",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
  };

  const first = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    request,
  );
  const replay = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    request,
  );

  assertEquals(replay, first);
  assertEquals(deps.createRideCalls, 1);
});

Deno.test("create replay bypasses a newly exhausted rate limit", async () => {
  const deps = new FakeRideApiDeps();
  const request = {
    action: "create",
    operationId: "123e4567-e89b-42d3-a456-426614174015",
    displayName: "Leader",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
  };
  const first = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    request,
  );
  deps.forceRateLimited.add("create");

  const replay = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    request,
  );

  assertEquals(replay, first);
  assertEquals(deps.createRideCalls, 1);
});

Deno.test("create replay rejects operation id reuse with different input", async () => {
  const deps = new FakeRideApiDeps();
  const request = {
    action: "create",
    operationId: "123e4567-e89b-42d3-a456-426614174011",
    displayName: "Leader",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
  };
  await handleRideApiAction(deps, { userId: "leader-1" }, request);

  const conflict = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    { ...request, destinationName: "Different destination" },
  );

  assertEquals(conflict, { error: "operation_id_conflict" });
  assertEquals(deps.createRideCalls, 1);
});

Deno.test("create operation state is owner scoped and survives ride deletion", async () => {
  const deps = new FakeRideApiDeps();
  const operationId = "123e4567-e89b-42d3-a456-426614174012";
  const created = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "create",
    operationId,
    displayName: "Leader",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
  });
  const ride = created.ride as RideRecord;
  const member = created.member as RideMemberRecord;
  deps.rides.delete(ride.id);
  deps.membersByRide.delete(ride.id);

  const recovered = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    { action: "create_operation_state", operationId },
  );
  assertEquals(recovered, {
    operationId,
    status: "succeeded",
    rideId: ride.id,
    memberId: member.id,
    resultAvailable: false,
  });

  const otherUser = await handleRideApiAction(
    deps,
    { userId: "other-user" },
    { action: "create_operation_state", operationId },
  );
  assertEquals(otherUser, { error: "operation_not_found" });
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

Deno.test("leader may update ride endpoints only while the ride is waiting", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({
    status: "waiting",
    travelMode: "DRIVE",
    activeRouteVersion: 2,
  });
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "rider-1", "rider");

  const updateBody = {
    action: "update_ride_details",
    rideId: ride.id,
    originPlaceId: "new-origin-place",
    originName: "New Origin",
    originLat: 12.1,
    originLng: 77.1,
    destinationPlaceId: "new-destination-place",
    destinationName: "New Destination",
    destinationLat: 12.2,
    destinationLng: 77.2,
  };

  const asRider = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    updateBody,
  );
  assertEquals(asRider, { error: "leader_only" });

  const asLeader = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    updateBody,
  );

  const updated = asLeader.ride as RideRecord;

  assertEquals(updated.id, ride.id);
  assertEquals(updated.code, ride.code);

  assertEquals(updated.originPlaceId, "new-origin-place");
  assertEquals(updated.originName, "New Origin");
  assertEquals(updated.originLat, 12.1);
  assertEquals(updated.originLng, 77.1);

  assertEquals(updated.destinationPlaceId, "new-destination-place");
  assertEquals(updated.destinationName, "New Destination");
  assertEquals(updated.destinationLat, 12.2);
  assertEquals(updated.destinationLng, 77.2);

  // Endpoint edits must not reset the selected vehicle mode.
  assertEquals(updated.travelMode, "DRIVE");

  // The previously selected route no longer matches the edited endpoints.
  assertEquals(updated.activeRouteVersion, null);

  deps.rides.set(ride.id, {
    ...updated,
    status: "active",
  });

  const whileActive = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    {
      ...updateBody,
      destinationName: "Another Destination",
    },
  );

  assertEquals(whileActive, {
    error: "active_route_change_not_enabled",
  });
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

Deno.test("select_route stores ETAs derived from revalidated provider legs", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.routeLegDurationsS = [120, 300, 480];
  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
    waypoints: [
      { placeId: "fuel", name: "Fuel", lat: 1, lng: 2, dwellS: 300 },
      { placeId: "rest", name: "Rest", lat: 2, lng: 3, dwellS: 0 },
    ],
  });
  const route = result.activeRoute as RideRouteRecord;
  assertEquals(route.waypoints?.map((stop) => stop.etaS), [120, 720]);
  assertEquals(deps.routeCandidateCalls[0].waypoints[1].placeId, "rest");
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
    candidate: {
      routeToken: "token-2",
      encodedPolyline: "poly-2",
      distanceM: 1200,
      durationS: 500,
    },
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

Deno.test("state keeps ride and route versions consistent during replacement", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  for (let index = 0; index < 2; index++) {
    await handleRideApiAction(deps, { userId: "leader-1" }, {
      action: "select_route",
      rideId: ride.id,
      candidate,
    });
  }
  deps.rides.set(ride.id, {
    ...deps.rides.get(ride.id)!,
    activeRouteVersion: 1,
  });
  deps.getActiveRoute = (rideId: string, version?: number | null) => {
    const currentRide = deps.rides.get(rideId)!;
    deps.rides.set(rideId, { ...currentRide, activeRouteVersion: 2 });
    const selectedVersion = version === undefined ? 2 : version;
    return Promise.resolve(
      deps.routesByRide.get(rideId)?.find((route) =>
        route.version === selectedVersion
      ) ?? null,
    );
  };

  const state = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "state",
    rideId: ride.id,
  });

  assertEquals((state.ride as RideRecord).activeRouteVersion, 1);
  assertEquals((state.activeRoute as RideRouteRecord).version, 1);
  assertEquals(deps.rides.get(ride.id)!.activeRouteVersion, 2);
});

Deno.test("state does not attach a newly selected route to an older unselected ride", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "select_route",
    rideId: ride.id,
    candidate,
  });
  deps.rides.set(ride.id, {
    ...deps.rides.get(ride.id)!,
    activeRouteVersion: null,
  });
  deps.getActiveRoute = (rideId: string, version?: number | null) => {
    deps.rides.set(rideId, {
      ...deps.rides.get(rideId)!,
      activeRouteVersion: 1,
    });
    const selectedVersion = version === undefined ? 1 : version;
    return Promise.resolve(
      deps.routesByRide.get(rideId)?.find((route) =>
        route.version === selectedVersion
      ) ?? null,
    );
  };

  const state = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "state",
    rideId: ride.id,
  });

  assertEquals((state.ride as RideRecord).activeRouteVersion, null);
  assertEquals(state.activeRoute, null);
  assertEquals(deps.rides.get(ride.id)!.activeRouteVersion, 1);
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
  assertEquals(deps.cleanedRideIds, [ride.id]);
  assertEquals(laterState, { error: "ride_not_found" });
});

Deno.test("ending a ride deletes all ride-scoped event data", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedEvent(ride.id, "leader-1", {
    type: "talk",
    payload: { text: "Meet at the next stop" },
  });
  deps.seedEvent(ride.id, "leader-1");

  await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "end",
    rideId: ride.id,
  });

  assertEquals(deps.events, []);
});

Deno.test("account deletion requires explicit confirmation from an active leader", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "leader-1", "leader");

  const rejectedDeletion = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    { action: "delete_account", endLedRides: false },
  );

  assertEquals(rejectedDeletion, {
    error: "leader_must_end_before_account_delete",
  });
  assertEquals(deps.cleanedRideIds, []);
});

Deno.test("account deletion validates endLedRides as a literal boolean", async () => {
  const deps = new FakeRideApiDeps();

  const result = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    { action: "delete_account", endLedRides: "false" },
  );

  assertEquals(result, { error: "invalid_end_led_rides" });
  assertEquals(deps.atomicDeleteAccountCalls, 0);
});

Deno.test("rider account deletion prepares and completes identity cleanup", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "rider-1", "rider");

  const riderDeletion = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    { action: "delete_account", endLedRides: false },
  );

  assertEquals(riderDeletion, { deletion: "complete" });
  assertEquals(deps.cleanupUserIds, ["rider-1"]);
});

Deno.test("confirmed leader account deletion ends the ride before cleanup", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.seedMember(ride.id, "guest-1", "rider");

  const result = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    { action: "delete_account", endLedRides: true },
  );

  assertEquals(result, { deletion: "complete" });
  assertEquals(deps.atomicEndCalls, 1);
  assertEquals(deps.cleanedRideIds, [ride.id]);
  assertEquals(deps.cleanupUserIds.sort(), ["guest-1", "leader-1"]);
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
    text: "Break - 5 minutes",
    category: "break",
    senderName: "rider-1",
  });
  assertEquals(invalid, { error: "invalid_message" });
});

Deno.test("group messages require an active membership in the target ride", async () => {
  const deps = new FakeRideApiDeps();
  const rideA = deps.seedRide({ status: "active" });
  const rideB = deps.seedRide({ status: "active" });
  const waitingRide = deps.seedRide({ status: "waiting" });
  deps.seedMember(rideA.id, "rider-1", "rider");
  deps.seedMember(waitingRide.id, "rider-1", "rider");

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "create_event",
    rideId: rideB.id,
    eventId: "34343434-3434-4434-8434-343434343434",
    type: "groupMessage",
    payload: { text: "Injected message" },
  });
  const inactive = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    {
      action: "create_event",
      rideId: waitingRide.id,
      eventId: "36363636-3636-4636-8636-363636363636",
      type: "groupMessage",
      payload: { text: "Too early" },
    },
  );

  assertEquals(result, { error: "not_a_member" });
  assertEquals(inactive, { error: "ride_not_active" });
  assertEquals(deps.events, []);
});

Deno.test("group message sender identity is always server-derived", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  const member = deps.seedMember(ride.id, "rider-1", "rider");
  member.displayName = "Actual Rider";

  const result = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "create_event",
    rideId: ride.id,
    eventId: "35353535-3535-4535-8535-353535353535",
    type: "groupMessage",
    payload: { text: "Hello", senderName: "Forged Rider" },
  });

  assertEquals(
    (result.event as RideEventRecord).payload.senderName,
    "Actual Rider",
  );
});

Deno.test("chat history and sender identity survive leave and rejoin", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active" });
  const originalMember = await deps.addMember(
    ride.id,
    "rider-1",
    "Aman Kumar",
    "rider",
  );

  await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "create_event",
    rideId: ride.id,
    eventId: "44444444-4444-4444-8444-444444444444",
    type: "groupMessage",
    payload: { text: "I will rejoin shortly" },
  });
  await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "leave",
    rideId: ride.id,
  });
  const rejoined = await handleRideApiAction(
    deps,
    { userId: "rider-1" },
    { action: "join", code: ride.code, displayName: "Aman Kumar" },
  );

  const events = rejoined.events as RideEventRecord[];
  assertEquals(events.length, 1);
  assertEquals(events[0].payload.senderName, "Aman Kumar");
  assertEquals(events[0].payload.text, "I will rejoin shortly");
  const riderMembers = (rejoined.members as RideMemberRecord[]).filter((
    member,
  ) => member.userId === "rider-1");
  assertEquals(riderMembers.length, 1);
  assertEquals(riderMembers[0].id, originalMember.id);
  assertEquals(riderMembers[0].leftAt, null);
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

Deno.test("SOS route summary treats an unavailable Google route as optional", async () => {
  const { deps, ride, sos } = sosRouteScenario();
  deps.fastestRouteError = new Error(
    "Routes response missing a valid first route",
  );

  const result = await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(result, { routeSummary: null });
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

Deno.test("SOS route summary reuses a cached result instead of calling Google Routes again", async () => {
  const { deps, ride, sender, sos } = sosRouteScenario();
  deps.latestLocations.push(latestLocation(ride.id, sender.id));

  const first = await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );
  const second = await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(deps.fastestRouteCalls.length, 1);
  assertEquals(second.routeSummary, first.routeSummary);
});

Deno.test("SOS route summary computes separately per responder", async () => {
  const { deps, ride, sender, sos } = sosRouteScenario();
  deps.seedMember(ride.id, "second-receiver", "rider");
  deps.latestLocations.push(latestLocation(ride.id, sender.id));

  await handleRideApiAction(
    deps,
    { userId: "receiver" },
    sosRouteRequest(ride.id, sos.id),
  );
  await handleRideApiAction(
    deps,
    { userId: "second-receiver" },
    sosRouteRequest(ride.id, sos.id),
  );

  assertEquals(deps.fastestRouteCalls.length, 2);
});

Deno.test("rate limiting: allowed request passes through and checks every configured window", async () => {
  const deps = new FakeRideApiDeps();

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "create",
    operationId: "123e4567-e89b-42d3-a456-426614174020",
    displayName: "Leader",
    originName: "Origin",
    destinationName: "Destination",
    originLat: 1,
    originLng: 2,
    destinationLat: 3,
    destinationLng: 4,
  });

  assertEquals("error" in result, false);
  assertEquals(deps.rateLimitCalls, [{
    subject: "user:leader-1",
    action: "create",
    scopeId: null,
    windowSeconds: 3600,
    maxCount: 5,
  }]);
});

Deno.test("rate limiting: over-limit request is rejected with 429-mappable error and retry-after", async () => {
  const deps = new FakeRideApiDeps();
  deps.forceRateLimited.add("create");

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "create",
    operationId: "123e4567-e89b-42d3-a456-426614174021",
    displayName: "Leader",
    originName: "Origin",
    destinationName: "Destination",
    originLat: 1,
    originLng: 2,
    destinationLat: 3,
    destinationLng: 4,
  });

  assertEquals(result.error, "rate_limited");
  assertEquals(typeof result.retryAfterSeconds, "number");
  assertEquals((result.retryAfterSeconds as number) > 0, true);
});

Deno.test("rate limiting: separate users get independent counters", async () => {
  const deps = new FakeRideApiDeps();
  deps.forceRateLimited.add("state");
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "rider-a", "rider");
  deps.seedMember(ride.id, "rider-b", "rider");

  const resultA = await handleRideApiAction(deps, { userId: "rider-a" }, {
    action: "state",
    rideId: ride.id,
  });

  assertEquals(resultA.error, "rate_limited");
  assertEquals(
    deps.rateLimitCalls.some((call) => call.subject === "user:rider-a"),
    true,
  );
  assertEquals(
    deps.rateLimitCalls.some((call) => call.subject === "user:rider-b"),
    false,
  );
});

Deno.test("rate limiting: state and location are scoped per ride, not just per user", async () => {
  const deps = new FakeRideApiDeps();
  const rideOne = deps.seedRide({ status: "active" });
  const rideTwo = deps.seedRide({ status: "active" });
  deps.seedMember(rideOne.id, "rider-a", "rider");
  deps.seedMember(rideTwo.id, "rider-a", "rider");

  await handleRideApiAction(deps, { userId: "rider-a" }, {
    action: "state",
    rideId: rideOne.id,
  });
  await handleRideApiAction(deps, { userId: "rider-a" }, {
    action: "state",
    rideId: rideTwo.id,
  });

  const scopes = deps.rateLimitCalls.filter((call) => call.action === "state")
    .map((call) => call.scopeId);
  assertEquals(scopes, [rideOne.id, rideTwo.id]);
});

Deno.test("rate limiting: preview and join share one rate-limit bucket", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "waiting" });

  await handleRideApiAction(deps, { userId: "someone" }, {
    action: "preview",
    code: ride.code,
  });
  await handleRideApiAction(deps, { userId: "someone" }, {
    action: "join",
    code: ride.code,
    displayName: "Someone",
  });

  const actions = deps.rateLimitCalls.map((call) => call.action);
  assertEquals(actions, ["ride_lookup", "ride_lookup"]);
});

Deno.test("rate limiting: SOS creation is never throttled", async () => {
  const deps = new FakeRideApiDeps();
  deps.forceRateLimited.add("create");
  deps.forceRateLimited.add("chat_message");
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "rider-a", "rider");

  const result = await handleRideApiAction(deps, { userId: "rider-a" }, {
    action: "create_event",
    rideId: ride.id,
    eventId: "11111111-1111-4111-8111-111111111111",
    type: "sos",
  });

  assertEquals("error" in result, false);
  assertEquals(
    deps.rateLimitCalls.some((call) => call.action === "chat_message"),
    false,
  );
});

Deno.test("rate limiting: chat messages are limited even outside the 2-second cooldown window", async () => {
  const deps = new FakeRideApiDeps();
  deps.forceRateLimited.add("chat_message");
  const ride = deps.seedRide({ status: "active" });
  deps.seedMember(ride.id, "rider-a", "rider");

  const result = await handleRideApiAction(deps, { userId: "rider-a" }, {
    action: "create_event",
    rideId: ride.id,
    eventId: "11111111-1111-4111-8111-111111111111",
    type: "groupMessage",
    payload: { presetCode: "all_good" },
  });

  assertEquals(result.error, "rate_limited");
});

function baseEntitlement(
  overrides: Partial<EntitlementRecord> = {},
): EntitlementRecord {
  return {
    userId: "user-1",
    plan: "free",
    trialStartedAt: null,
    trialExpiresAt: null,
    trialConsumed: false,
    entitlementSource: "none",
    entitlementValidUntil: null,
    ...overrides,
  };
}

Deno.test("entitlement_state: a new user gets free with trialConsumed false", async () => {
  const deps = new FakeRideApiDeps();

  const result = await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "entitlement_state",
  });

  assertEquals(result.effectivePlan, "free");
  assertEquals(result.trialConsumed, false);
  assertEquals(result.trialExpiresAt, null);
  assertEquals(result.entitlementValidUntil, null);
  assertEquals(typeof result.serverTime, "string");
});

Deno.test("entitlement_state: lazy creation only happens once per user", async () => {
  const deps = new FakeRideApiDeps();

  await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "entitlement_state",
  });
  await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "entitlement_state",
  });

  assertEquals(deps.entitlements.size, 1);
});

Deno.test("entitlement_state: repeated calls return the same underlying row", async () => {
  const deps = new FakeRideApiDeps();
  deps.entitlements.set(
    "user-1",
    baseEntitlement({ userId: "user-1", plan: "premium" }),
  );

  const first = await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "entitlement_state",
  });
  const second = await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "entitlement_state",
  });

  assertEquals(first.effectivePlan, second.effectivePlan);
  assertEquals(deps.entitlementReads, 2);
});

Deno.test("entitlement_state: client cannot choose another userId", async () => {
  const deps = new FakeRideApiDeps();
  deps.entitlements.set(
    "user-2",
    baseEntitlement({ userId: "user-2", plan: "premium" }),
  );

  // Even though the body claims to be user-2, identity comes only from `auth`.
  const result = await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "entitlement_state",
    userId: "user-2",
  });

  assertEquals(result.effectivePlan, "free");
});

Deno.test("entitlement_state is rate limited", async () => {
  const deps = new FakeRideApiDeps();
  deps.forceRateLimited.add("entitlement_state");

  const result = await handleRideApiAction(deps, { userId: "user-1" }, {
    action: "entitlement_state",
  });

  assertEquals(result.error, "rate_limited");
});

Deno.test("computeEffectivePlan: expired trial reports free", () => {
  const entitlement = baseEntitlement({
    plan: "trial",
    entitlementValidUntil: "2026-01-01T00:00:00.000Z",
  });
  const effective = computeEffectivePlan(
    entitlement,
    new Date("2026-01-02T00:00:00.000Z"),
  );
  assertEquals(effective, "free");
});

Deno.test("computeEffectivePlan: expired premium reports free", () => {
  const entitlement = baseEntitlement({
    plan: "premium",
    entitlementValidUntil: "2026-01-01T00:00:00.000Z",
  });
  const effective = computeEffectivePlan(
    entitlement,
    new Date("2026-01-02T00:00:00.000Z"),
  );
  assertEquals(effective, "free");
});

Deno.test("computeEffectivePlan: exactly at expiry reports free (>=, not >)", () => {
  const entitlement = baseEntitlement({
    plan: "trial",
    entitlementValidUntil: "2026-01-01T00:00:00.000Z",
  });
  const effective = computeEffectivePlan(
    entitlement,
    new Date("2026-01-01T00:00:00.000Z"),
  );
  assertEquals(effective, "free");
});

Deno.test("computeEffectivePlan: valid trial before expiry reports trial", () => {
  const entitlement = baseEntitlement({
    plan: "trial",
    entitlementValidUntil: "2026-01-02T00:00:00.000Z",
  });
  const effective = computeEffectivePlan(
    entitlement,
    new Date("2026-01-01T00:00:00.000Z"),
  );
  assertEquals(effective, "trial");
});

Deno.test("computeEffectivePlan: missing expiry on a non-free plan fails closed to free", () => {
  const entitlement = baseEntitlement({
    plan: "premium",
    entitlementValidUntil: null,
  });
  const effective = computeEffectivePlan(entitlement, new Date());
  assertEquals(effective, "free");
});

Deno.test("computeEffectivePlan: invalid expiry timestamp fails closed to free", () => {
  const entitlement = baseEntitlement({
    plan: "trial",
    entitlementValidUntil: "not-a-real-date",
  });
  const effective = computeEffectivePlan(entitlement, new Date());
  assertEquals(effective, "free");
});

Deno.test("route previews preserve typed stop plans and reject non-stop kinds before provider calls", async () => {
  const deps = new FakeRideApiDeps();
  const stop = {
    placeId: "fuel",
    name: "Fuel stop",
    lat: 1.5,
    lng: 2.5,
    stopType: "planned_stop",
    category: "fuel",
    dwellS: 300,
    notes: "Meet at the entrance",
  };
  const body = {
    action: "route_preview",
    originPlaceId: "origin",
    originName: "Origin",
    originLat: 1,
    originLng: 2,
    destinationPlaceId: "destination",
    destinationName: "Destination",
    destinationLat: 3,
    destinationLng: 4,
    travelMode: "DRIVE",
    waypoints: [stop],
  };
  const preview = await handleRideApiAction(deps, { userId: "leader-1" }, body);
  assertEquals(preview.waypoints, [stop]);
  assertEquals(deps.routeCandidateCalls[0].waypoints, [stop]);
  for (
    const changed of [
      { stopType: "regroup_point" },
      { stopType: "sos" },
      { dwellS: -1 },
      { dwellS: 7201 },
      { notes: "x".repeat(161) },
    ]
  ) {
    const invalid = await handleRideApiAction(deps, { userId: "leader-1" }, {
      ...body,
      waypoints: [{ ...stop, ...changed }],
    });
    assertEquals(invalid.error, "invalid_waypoints");
  }
  assertEquals(deps.routeCandidateCalls.length, 1);
});

Deno.test("route preview validates a Create route without creating a ride", async () => {
  const deps = new FakeRideApiDeps();
  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "route_preview",
    originPlaceId: "origin-place",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationPlaceId: "destination-place",
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
    travelMode: "TWO_WHEELER",
  });
  assertEquals((result.candidates as unknown[]).length, 2);
  assertEquals(deps.createRideCalls, 0);
  assertEquals(deps.rides.size, 0);
});

Deno.test("route preview rejects oversized waypoint IDs before provider calls", async () => {
  const deps = new FakeRideApiDeps();
  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "route_preview",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
    travelMode: "TWO_WHEELER",
    waypoints: [{ placeId: "x".repeat(257), name: "Stop", lat: 13, lng: 77 }],
  });

  assertEquals(result, { error: "invalid_waypoints" });
  assertEquals(deps.routeCandidateCalls.length, 0);
});

Deno.test("route preview accepts a 256-character waypoint ID", async () => {
  const deps = new FakeRideApiDeps();
  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "route_preview",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
    travelMode: "TWO_WHEELER",
    waypoints: [{ placeId: "x".repeat(256), name: "Stop", lat: 13, lng: 77 }],
  });

  assertEquals((result.candidates as unknown[]).length, 2);
  assertEquals(deps.routeCandidateCalls.length, 1);
});

Deno.test("route progress records rider arrival and requires leader resume or skip", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 1 });
  const leader = deps.seedMember(ride.id, "leader-1", "leader");
  const rider = deps.seedMember(ride.id, "rider-1", "rider");
  await deps.insertRideRoute({
    rideId: ride.id,
    version: 1,
    routeToken: candidate.routeToken,
    encodedPolyline: candidate.encodedPolyline,
    distanceM: candidate.distanceM,
    durationS: candidate.durationS,
    originPlaceId: null,
    originName: "Origin",
    originLat: 1,
    originLng: 2,
    destinationPlaceId: "destination",
    destinationName: "Destination",
    destinationLat: 3,
    destinationLng: 4,
    travelMode: "DRIVE",
    createdBy: "leader-1",
    waypoints: [
      { placeId: "fuel", name: "Fuel", lat: 2, lng: 3 },
      { placeId: "rest", name: "Rest", lat: 2.5, lng: 3.5 },
    ],
  });
  const send = (
    userId: string,
    progressAction: string,
    stopIndex: number,
    operationId: string,
  ) =>
    handleRideApiAction(deps, { userId }, {
      action: "route_progress",
      rideId: ride.id,
      routeVersion: 1,
      stopIndex,
      progressAction,
      operationId,
    });

  const arrived = await send(
    "rider-1",
    "arrive",
    0,
    "123e4567-e89b-42d3-a456-426614174341",
  );
  assertEquals(arrived.progress, {
    routeVersion: 1,
    nextStopIndex: 0,
    status: "waiting",
    arrivedMemberIds: [rider.id],
  });
  assertEquals(
    await send(
      "rider-1",
      "arrive",
      0,
      "123e4567-e89b-42d3-a456-426614174341",
    ),
    arrived,
  );

  assertEquals(
    await send(
      "rider-1",
      "resume",
      0,
      "123e4567-e89b-42d3-a456-426614174342",
    ),
    { error: "leader_only" },
  );
  assertEquals(
    await send(
      "leader-1",
      "resume",
      0,
      "123e4567-e89b-42d3-a456-426614174345",
    ),
    { error: "group_not_ready" },
  );
  await send(
    "leader-1",
    "arrive",
    0,
    "123e4567-e89b-42d3-a456-426614174346",
  );
  assertEquals(
    (await send(
      "leader-1",
      "resume",
      0,
      "123e4567-e89b-42d3-a456-426614174343",
    )).progress,
    {
      routeVersion: 1,
      nextStopIndex: 1,
      status: "en_route",
      arrivedMemberIds: [],
    },
  );
  assertEquals(
    (await send(
      "leader-1",
      "skip",
      1,
      "123e4567-e89b-42d3-a456-426614174344",
    )).progress,
    {
      routeVersion: 1,
      nextStopIndex: 2,
      status: "en_route",
      arrivedMemberIds: [],
    },
  );
  assertEquals(leader.role, "leader");
});

Deno.test("route progress exposes raw SQL readiness errors to the client", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ status: "active", activeRouteVersion: 1 });
  deps.seedMember(ride.id, "leader-1", "leader");
  deps.updateRouteProgress = () =>
    Promise.reject({ message: "group_not_ready" });

  const result = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "route_progress",
    rideId: ride.id,
    routeVersion: 1,
    stopIndex: 0,
    progressAction: "resume",
    operationId: "123e4567-e89b-42d3-a456-426614174349",
  });

  assertEquals(result, { error: "group_not_ready" });
});

Deno.test("Create with selected route returns one waiting ride with that route", async () => {
  const deps = new FakeRideApiDeps();
  const request = {
    action: "create",
    operationId: "123e4567-e89b-42d3-a456-426614174030",
    displayName: "Leader",
    originName: "Origin",
    originLat: 12.9,
    originLng: 77.6,
    destinationName: "Destination",
    destinationLat: 13,
    destinationLng: 77.7,
    travelMode: "TWO_WHEELER",
    selectedRoute: candidate,
  };
  const first = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    request,
  );
  const replay = await handleRideApiAction(
    deps,
    { userId: "leader-1" },
    request,
  );
  assertEquals((first.ride as RideRecord).status, "waiting");
  assertEquals(
    (first.activeRoute as RideRouteRecord).routeToken,
    candidate.routeToken,
  );
  assertEquals(replay, first);
  assertEquals(deps.createRideCalls, 1);
});

Deno.test("typed Join operation can be recovered and conflicting reuse is rejected", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide();
  deps.seedMember(ride.id, "leader-1", "leader");
  const operationId = "123e4567-e89b-42d3-a456-426614174031";
  const joined = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "join",
    operationId,
    code: ride.code,
    displayName: "Rider",
  });
  const recovered = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "operation_state",
    operationId,
    operationType: "join",
  });
  const conflict = await handleRideApiAction(deps, { userId: "rider-1" }, {
    action: "join",
    operationId,
    code: ride.code,
    displayName: "Different",
  });
  assertEquals(
    (recovered.ride as RideRecord).id,
    (joined.ride as RideRecord).id,
  );
  assertEquals(recovered.operationType, "join");
  assertEquals(conflict, { error: "operation_id_conflict" });
});

Deno.test("phone and car Start race performs one transition and converge", async () => {
  const deps = new FakeRideApiDeps();
  const ride = deps.seedRide({ activeRouteVersion: 1 });
  deps.seedMember(ride.id, "leader-1", "leader");
  const operationId = "123e4567-e89b-42d3-a456-426614174032";
  const [phone, car] = await Promise.all([
    handleRideApiAction(deps, { userId: "leader-1" }, {
      action: "start",
      rideId: ride.id,
    }),
    handleRideApiAction(deps, { userId: "leader-1" }, {
      action: "start",
      rideId: ride.id,
      operationId,
    }),
  ]);
  const recovered = await handleRideApiAction(deps, { userId: "leader-1" }, {
    action: "operation_state",
    operationId,
    operationType: "start",
  });
  assertEquals((phone.ride as RideRecord).status, "active");
  assertEquals((car.ride as RideRecord).status, "active");
  assertEquals((recovered.ride as RideRecord).status, "active");
  assertEquals(recovered.operationType, "start");
  assertEquals(deps.atomicStartCalls, 1);
});
