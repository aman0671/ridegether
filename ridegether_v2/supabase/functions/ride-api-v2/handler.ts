import {
  computeRouteCandidates,
  getPlace,
  type PlaceDetails,
  type PlaceSuggestion,
  type RouteCandidate,
  searchPlaces,
  type TravelMode,
} from "./route_helpers.ts";

export type RideStatus = "waiting" | "active" | "ended";
export type MemberRole = "leader" | "rider";

export interface RideRecord {
  id: string;
  code: string;
  name: string | null;
  leaderUserId: string;
  status: RideStatus;
  originPlaceId: string | null;
  originName: string;
  originLat: number;
  originLng: number;
  destinationPlaceId: string | null;
  destinationName: string;
  destinationLat: number;
  destinationLng: number;
  travelMode: TravelMode;
  behindThresholdM: number;
  activeRouteVersion: number | null;
  startedAt: string | null;
  endedAt: string | null;
}

export interface RideMemberRecord {
  id: string;
  rideId: string;
  userId: string;
  displayName: string;
  role: MemberRole;
  joinedAt: string;
  avatarPath: string | null;
}

export interface RideRouteRecord {
  id: string;
  rideId: string;
  version: number;
  routeToken: string;
  encodedPolyline: string;
  distanceM: number;
  durationS: number;
  originPlaceId: string | null;
  originName: string;
  originLat: number;
  originLng: number;
  destinationPlaceId: string | null;
  destinationName: string;
  destinationLat: number;
  destinationLng: number;
  travelMode: TravelMode;
  createdBy: string;
  createdAt: string;
}

export interface LastLocationRecord {
  rideId: string;
  memberId: string;
  latitude: number;
  longitude: number;
  speedMps: number | null;
  headingDeg: number | null;
  accuracyM: number | null;
  routeProgressM: number | null;
  navigationState: "onRoute" | "offRoute" | "rejoining" | "arrived" | null;
  routeVersion: number | null;
  recordedAt: string;
}

export type UpsertLocationInput =
  & Omit<
    LastLocationRecord,
    "routeProgressM" | "navigationState" | "routeVersion"
  >
  & {
    routeProgressM: number;
    navigationState: "onRoute" | "offRoute" | "rejoining" | "arrived";
    routeVersion: number;
  };

export interface RideEventRecord {
  id: string;
  rideId: string;
  memberId: string;
  type: string;
  status: string;
  createdAt: string;
}

export class RideApiError extends Error {
  constructor(public readonly code: string) {
    super(code);
  }
}

export interface AuthContext {
  userId: string;
}

export interface CreateRideInput {
  leaderUserId: string;
  displayName: string;
  name: string | null;
  originPlaceId: string | null;
  originName: string;
  originLat: number;
  originLng: number;
  destinationPlaceId: string | null;
  destinationName: string;
  destinationLat: number;
  destinationLng: number;
  travelMode: TravelMode;
  behindThresholdM: number;
}

export interface InsertRideRouteInput {
  rideId: string;
  version: number;
  routeToken: string;
  encodedPolyline: string;
  distanceM: number;
  durationS: number;
  originPlaceId: string | null;
  originName: string;
  originLat: number;
  originLng: number;
  destinationPlaceId: string | null;
  destinationName: string;
  destinationLat: number;
  destinationLng: number;
  travelMode: TravelMode;
  createdBy: string;
}

/** Backend-storage + Google-API contract the action handlers depend on. Real
 * production wiring lives in `createSupabaseRideApiDeps` below; tests inject an
 * in-memory fake implementing the same interface. */
export interface RideApiDeps {
  createRide(
    input: CreateRideInput,
  ): Promise<{ ride: RideRecord; member: RideMemberRecord }>;
  getRideByCode(code: string): Promise<RideRecord | null>;
  getRideById(rideId: string): Promise<RideRecord | null>;
  getMember(rideId: string, userId: string): Promise<RideMemberRecord | null>;
  addMember(
    rideId: string,
    userId: string,
    displayName: string,
    role: MemberRole,
  ): Promise<RideMemberRecord>;
  listMembers(rideId: string): Promise<RideMemberRecord[]>;
  listLatestLocations(rideId: string): Promise<LastLocationRecord[]>;
  upsertLatestLocation(input: UpsertLocationInput): Promise<void>;
  setMemberAvatar(
    memberId: string,
    avatarPath: string | null,
  ): Promise<RideMemberRecord>;
  listEvents(rideId: string): Promise<RideEventRecord[]>;
  getActiveRoute(rideId: string): Promise<RideRouteRecord | null>;
  selectRoute(
    input: Omit<InsertRideRouteInput, "version">,
  ): Promise<RideRouteRecord>;
  startRide(rideId: string, userId: string): Promise<RideRecord>;
  endRide(rideId: string, userId: string): Promise<RideRecord>;
  leaveRide(rideId: string, userId: string): Promise<void>;
  searchPlaces(input: string, sessionToken: string): Promise<PlaceSuggestion[]>;
  getPlaceDetails(placeId: string, sessionToken: string): Promise<PlaceDetails>;
  computeRouteCandidates(
    origin: PlaceDetails,
    destination: PlaceDetails,
    travelMode: TravelMode,
  ): Promise<RouteCandidate[]>;
}

function asNonEmptyString(value: unknown): string | null {
  return typeof value === "string" && value.trim().length > 0
    ? value.trim()
    : null;
}

function normalizeRideCode(value: unknown): string | null {
  const input = asNonEmptyString(value)?.toUpperCase().replace(/[\s-]+/g, "");
  if (!input) return null;
  return /^[A-Z0-9]{8}$/.test(input)
    ? `${input.slice(0, 4)}-${input.slice(4)}`
    : input;
}

function validCoordinate(
  value: number,
  minimum: number,
  maximum: number,
): boolean {
  return Number.isFinite(value) && value >= minimum && value <= maximum;
}

function optionalFiniteNumber(value: unknown): number | null | undefined {
  if (value == null) return null;
  return typeof value === "number" && Number.isFinite(value)
    ? value
    : undefined;
}

async function requireRide(
  deps: RideApiDeps,
  rideId: string,
): Promise<RideRecord> {
  const ride = await deps.getRideById(rideId);
  if (!ride || ride.status === "ended") {
    throw new RideApiError("ride_not_found");
  }
  return ride;
}

async function requireMember(
  deps: RideApiDeps,
  rideId: string,
  userId: string,
): Promise<RideMemberRecord> {
  const member = await deps.getMember(rideId, userId);
  if (!member) throw new RideApiError("not_a_member");
  return member;
}

function requireLeader(ride: RideRecord, userId: string): void {
  if (ride.leaderUserId !== userId) throw new RideApiError("leader_only");
}

async function buildStatePayload(
  deps: RideApiDeps,
  ride: RideRecord,
  member: RideMemberRecord,
) {
  const [members, locations, events, activeRoute] = await Promise.all([
    deps.listMembers(ride.id),
    deps.listLatestLocations(ride.id),
    deps.listEvents(ride.id),
    deps.getActiveRoute(ride.id),
  ]);
  return {
    ride,
    activeRoute,
    members,
    locations,
    events,
    myMemberId: member.id,
  };
}

async function handleCreate(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const displayName = asNonEmptyString(body.displayName);
  if (!displayName) throw new RideApiError("display_name_required");

  const originName = asNonEmptyString(body.originName);
  const destinationName = asNonEmptyString(body.destinationName);
  const originLat = Number(body.originLat);
  const originLng = Number(body.originLng);
  const destinationLat = Number(body.destinationLat);
  const destinationLng = Number(body.destinationLng);
  const behindThresholdM = typeof body.behindThresholdM === "number"
    ? body.behindThresholdM
    : 800;
  if (
    !originName ||
    !destinationName ||
    !validCoordinate(originLat, -90, 90) ||
    !validCoordinate(originLng, -180, 180) ||
    !validCoordinate(destinationLat, -90, 90) ||
    !validCoordinate(destinationLng, -180, 180) ||
    !Number.isInteger(behindThresholdM) ||
    behindThresholdM < 100 ||
    behindThresholdM > 10000
  ) {
    throw new RideApiError("invalid_ride_details");
  }

  const created = await deps.createRide({
    leaderUserId: auth.userId,
    displayName,
    name: asNonEmptyString(body.name),
    originPlaceId: asNonEmptyString(body.originPlaceId),
    originName,
    originLat,
    originLng,
    destinationPlaceId: asNonEmptyString(body.destinationPlaceId),
    destinationName,
    destinationLat,
    destinationLng,
    travelMode: body.travelMode === "TWO_WHEELER" ? "TWO_WHEELER" : "DRIVE",
    behindThresholdM,
  });

  return { ride: created.ride, member: created.member };
}

async function handlePreview(deps: RideApiDeps, body: Record<string, unknown>) {
  const code = normalizeRideCode(body.code);
  if (!code) throw new RideApiError("ride_not_found");
  const ride = await deps.getRideByCode(code);
  if (!ride || ride.status === "ended") {
    throw new RideApiError("ride_not_found");
  }
  return { ride };
}

async function handleJoin(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const code = normalizeRideCode(body.code);
  if (!code) throw new RideApiError("ride_not_found");
  const ride = await deps.getRideByCode(code);
  if (!ride || ride.status === "ended") {
    throw new RideApiError("ride_not_found");
  }

  let member = await deps.getMember(ride.id, auth.userId);
  if (!member) {
    const displayName = asNonEmptyString(body.displayName);
    if (!displayName) throw new RideApiError("display_name_required");
    const role: MemberRole = ride.leaderUserId === auth.userId
      ? "leader"
      : "rider";
    member = await deps.addMember(ride.id, auth.userId, displayName, role);
  }

  return buildStatePayload(deps, ride, member);
}

async function handleState(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  const member = await requireMember(deps, ride.id, auth.userId);
  return buildStatePayload(deps, ride, member);
}

async function handleRouteOptions(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);

  const origin: PlaceDetails = {
    placeId: ride.originPlaceId ?? "",
    name: ride.originName,
    lat: ride.originLat,
    lng: ride.originLng,
  };
  const destination: PlaceDetails = {
    placeId: ride.destinationPlaceId ?? "",
    name: ride.destinationName,
    lat: ride.destinationLat,
    lng: ride.destinationLng,
  };

  const candidates = await deps.computeRouteCandidates(
    origin,
    destination,
    ride.travelMode,
  );
  return { candidates };
}

async function handleSelectRoute(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);

  if (ride.status === "active") {
    throw new RideApiError("active_route_change_not_enabled");
  }

  const candidate = body.candidate as Record<string, unknown> | undefined;
  if (
    !candidate ||
    typeof candidate.routeToken !== "string" ||
    typeof candidate.encodedPolyline !== "string" ||
    typeof candidate.distanceM !== "number" ||
    typeof candidate.durationS !== "number" ||
    !candidate.routeToken || !candidate.encodedPolyline ||
    !Number.isInteger(candidate.distanceM) || candidate.distanceM <= 0 ||
    !Number.isInteger(candidate.durationS) || candidate.durationS <= 0
  ) {
    throw new RideApiError("route_candidate_required");
  }

  const activeRoute = await deps.selectRoute({
    rideId: ride.id,
    routeToken: candidate.routeToken,
    encodedPolyline: candidate.encodedPolyline,
    distanceM: candidate.distanceM,
    durationS: candidate.durationS,
    originPlaceId: ride.originPlaceId,
    originName: ride.originName,
    originLat: ride.originLat,
    originLng: ride.originLng,
    destinationPlaceId: ride.destinationPlaceId,
    destinationName: ride.destinationName,
    destinationLat: ride.destinationLat,
    destinationLng: ride.destinationLng,
    travelMode: ride.travelMode,
    createdBy: auth.userId,
  });

  return { activeRoute };
}

async function handleStart(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);

  if (ride.activeRouteVersion == null) {
    throw new RideApiError("route_required");
  }

  const updated = await deps.startRide(ride.id, auth.userId);
  return { ride: updated };
}

async function handleEnd(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);
  return { ride: await deps.endRide(ride.id, auth.userId) };
}

async function handleLeave(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  await requireMember(deps, ride.id, auth.userId);
  if (ride.leaderUserId === auth.userId) {
    throw new RideApiError("leader_must_end");
  }
  await deps.leaveRide(ride.id, auth.userId);
  return { left: true };
}

async function handleLocation(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  const member = await requireMember(deps, ride.id, auth.userId);

  const latitude = body.latitude;
  const longitude = body.longitude;
  const routeProgressM = body.routeProgressM;
  const routeVersion = body.routeVersion;
  const recordedAt = body.recordedAt;
  const speedMps = optionalFiniteNumber(body.speedMps);
  const headingDeg = optionalFiniteNumber(body.headingDeg);
  const accuracyM = optionalFiniteNumber(body.accuracyM);
  const navigationStates = new Set([
    "onRoute",
    "offRoute",
    "rejoining",
    "arrived",
  ]);

  if (
    typeof latitude !== "number" || !validCoordinate(latitude, -90, 90) ||
    typeof longitude !== "number" || !validCoordinate(longitude, -180, 180) ||
    typeof routeProgressM !== "number" || !Number.isFinite(routeProgressM) ||
    typeof routeVersion !== "number" || !Number.isInteger(routeVersion) ||
    routeVersion <= 0 ||
    typeof body.navigationState !== "string" ||
    !navigationStates.has(body.navigationState) ||
    typeof recordedAt !== "string" || Number.isNaN(Date.parse(recordedAt)) ||
    Date.parse(recordedAt) > Date.now() + 30_000 ||
    speedMps === undefined || headingDeg === undefined ||
    accuracyM === undefined
  ) {
    throw new RideApiError("invalid_location");
  }
  if (ride.activeRouteVersion !== routeVersion) {
    throw new RideApiError("route_version_mismatch");
  }

  await deps.upsertLatestLocation({
    rideId: ride.id,
    memberId: member.id,
    latitude,
    longitude,
    speedMps,
    headingDeg,
    accuracyM,
    routeProgressM,
    navigationState: body
      .navigationState as UpsertLocationInput["navigationState"],
    routeVersion,
    recordedAt,
  });
  return { saved: true };
}

async function handleSetAvatar(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  const member = await requireMember(deps, ride.id, auth.userId);
  const avatarPath = body.avatarPath;
  if (avatarPath !== null && avatarPath !== `${auth.userId}/avatar.jpg`) {
    throw new RideApiError("invalid_avatar_path");
  }
  return { member: await deps.setMemberAvatar(member.id, avatarPath) };
}

async function handlePlaceSearch(
  deps: RideApiDeps,
  body: Record<string, unknown>,
) {
  const input = asNonEmptyString(body.input);
  const sessionToken = asNonEmptyString(body.sessionToken);
  if (!input || !sessionToken) return { suggestions: [] };
  const suggestions = await deps.searchPlaces(input, sessionToken);
  return { suggestions };
}

async function handlePlaceDetails(
  deps: RideApiDeps,
  body: Record<string, unknown>,
) {
  const placeId = asNonEmptyString(body.placeId);
  const sessionToken = asNonEmptyString(body.sessionToken);
  if (!placeId || !sessionToken) throw new RideApiError("place_required");
  const place = await deps.getPlaceDetails(placeId, sessionToken);
  return { place };
}

/** Single entrypoint the HTTP handler (and tests) dispatch every action through. */
export async function handleRideApiAction(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  try {
    switch (body.action) {
      case "create":
        return await handleCreate(deps, auth, body);
      case "preview":
        return await handlePreview(deps, body);
      case "join":
        return await handleJoin(deps, auth, body);
      case "state":
        return await handleState(deps, auth, body);
      case "route_options":
        return await handleRouteOptions(deps, auth, body);
      case "select_route":
        return await handleSelectRoute(deps, auth, body);
      case "start":
        return await handleStart(deps, auth, body);
      case "end":
        return await handleEnd(deps, auth, body);
      case "leave":
        return await handleLeave(deps, auth, body);
      case "location":
        return await handleLocation(deps, auth, body);
      case "set_avatar":
        return await handleSetAvatar(deps, auth, body);
      case "place_search":
        return await handlePlaceSearch(deps, body);
      case "place_details":
        return await handlePlaceDetails(deps, body);
      default:
        return { error: "unknown_action" };
    }
  } catch (error) {
    const knownCodes = new Set([
      "ride_not_found",
      "leader_only",
      "not_a_member",
      "leader_must_end",
      "route_required",
      "active_route_change_not_enabled",
    ]);
    if (
      error && typeof error === "object" && "message" in error &&
      knownCodes.has(String(error.message))
    ) {
      return { error: String(error.message) };
    }
    if (error instanceof RideApiError) {
      return { error: error.code };
    }
    console.error("ride-api unhandled error", error);
    return { error: "server_error" };
  }
}

// ---- HTTP entrypoint below. Not exercised by `deno test`; only runs when this file
// is the Deno program entry (`import.meta.main`), so importing it for unit tests never
// starts a server or touches env/network. Unverified against a live Supabase project. ----

function generateRideCode(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // no ambiguous 0/O/1/I
  const segment = (length: number) =>
    Array.from(
      { length },
      () =>
        alphabet[
          crypto.getRandomValues(new Uint32Array(1))[0] % alphabet.length
        ],
    ).join("");
  return `${segment(4)}-${segment(4)}`;
}

// deno-lint-ignore no-explicit-any
export function createSupabaseRideApiDeps(
  supabase: any,
  googleApiKey: string,
): RideApiDeps {
  const mapRide = (row: Record<string, unknown>): RideRecord => ({
    id: row.id as string,
    code: row.code as string,
    name: (row.name as string | null) ?? null,
    leaderUserId: row.leader_user_id as string,
    status: row.status as RideStatus,
    originPlaceId: (row.origin_place_id as string | null) ?? null,
    originName: row.origin_name as string,
    originLat: row.origin_lat as number,
    originLng: row.origin_lng as number,
    destinationPlaceId: (row.destination_place_id as string | null) ?? null,
    destinationName: row.destination_name as string,
    destinationLat: row.destination_lat as number,
    destinationLng: row.destination_lng as number,
    travelMode: (row.travel_mode as TravelMode) ?? "DRIVE",
    behindThresholdM: row.behind_threshold_m as number,
    activeRouteVersion: (row.active_route_version as number | null) ?? null,
    startedAt: (row.started_at as string | null) ?? null,
    endedAt: (row.ended_at as string | null) ?? null,
  });

  const mapMember = (row: Record<string, unknown>): RideMemberRecord => ({
    id: row.id as string,
    rideId: row.ride_id as string,
    userId: row.user_id as string,
    displayName: row.display_name as string,
    role: row.role as MemberRole,
    joinedAt: row.joined_at as string,
    avatarPath: (row.avatar_path as string | null) ?? null,
  });

  const mapRoute = (row: Record<string, unknown>): RideRouteRecord => ({
    id: row.id as string,
    rideId: row.ride_id as string,
    version: row.version as number,
    routeToken: row.route_token as string,
    encodedPolyline: row.encoded_polyline as string,
    distanceM: row.distance_m as number,
    durationS: row.duration_s as number,
    originPlaceId: (row.origin_place_id as string | null) ?? null,
    originName: row.origin_name as string,
    originLat: row.origin_lat as number,
    originLng: row.origin_lng as number,
    destinationPlaceId: (row.destination_place_id as string | null) ?? null,
    destinationName: row.destination_name as string,
    destinationLat: row.destination_lat as number,
    destinationLng: row.destination_lng as number,
    travelMode: (row.travel_mode as TravelMode) ?? "DRIVE",
    createdBy: row.created_by as string,
    createdAt: row.created_at as string,
  });

  return {
    async createRide(input) {
      for (let attempt = 0; attempt < 5; attempt++) {
        const { data, error } = await supabase.rpc("ride_api_v2_create", {
          p_user_id: input.leaderUserId,
          p_code: generateRideCode(),
          p_input: input,
        });
        if (!error) {
          return { ride: mapRide(data.ride), member: mapMember(data.member) };
        }
        if (error.code !== "23505") throw error;
      }
      throw new RideApiError("code_generation_failed");
    },

    async getRideByCode(code) {
      const { data, error } = await supabase.from("rides").select().eq(
        "code",
        code,
      ).maybeSingle();
      if (error) throw error;
      return data ? mapRide(data) : null;
    },

    async getRideById(rideId) {
      const { data, error } = await supabase.from("rides").select().eq(
        "id",
        rideId,
      ).maybeSingle();
      if (error) throw error;
      return data ? mapRide(data) : null;
    },

    async getMember(rideId, userId) {
      const { data: access, error: accessError } = await supabase.from(
        "ride_access",
      )
        .select("member_id").eq("ride_id", rideId).eq("user_id", userId)
        .maybeSingle();
      if (accessError) throw accessError;
      if (!access) return null;
      const { data, error } = await supabase.from("ride_members").select()
        .eq("id", access.member_id).eq("ride_id", rideId).eq("user_id", userId)
        .is("left_at", null).maybeSingle();
      if (error) throw error;
      return data ? mapMember(data) : null;
    },

    async addMember(rideId, userId, displayName, _role) {
      const { data, error } = await supabase.rpc("ride_api_v2_join", {
        p_ride_id: rideId,
        p_user_id: userId,
        p_display_name: displayName,
      }).single();
      if (error) throw error;
      return mapMember(data);
    },

    async listMembers(rideId) {
      const { data, error } = await supabase.from("ride_members").select().eq(
        "ride_id",
        rideId,
      ).is("left_at", null);
      if (error) throw error;
      return (data ?? []).map(mapMember);
    },

    async listLatestLocations(rideId) {
      const { data, error } = await supabase.from("last_locations").select().eq(
        "ride_id",
        rideId,
      );
      if (error) throw error;
      return (data ?? []).map((row: Record<string, unknown>) => ({
        rideId: row.ride_id as string,
        memberId: row.member_id as string,
        latitude: row.latitude as number,
        longitude: row.longitude as number,
        speedMps: (row.speed_mps as number | null) ?? null,
        headingDeg: (row.heading_deg as number | null) ?? null,
        accuracyM: (row.accuracy_m as number | null) ?? null,
        routeProgressM: (row.route_progress_m as number | null) ?? null,
        navigationState:
          (row.navigation_state as LastLocationRecord["navigationState"]) ??
            null,
        routeVersion: (row.route_version as number | null) ?? null,
        recordedAt: row.recorded_at as string,
      }));
    },

    async upsertLatestLocation(input) {
      const { error } = await supabase.from("last_locations").upsert({
        ride_id: input.rideId,
        member_id: input.memberId,
        latitude: input.latitude,
        longitude: input.longitude,
        speed_mps: input.speedMps,
        heading_deg: input.headingDeg,
        accuracy_m: input.accuracyM,
        route_progress_m: input.routeProgressM,
        navigation_state: input.navigationState,
        route_version: input.routeVersion,
        recorded_at: input.recordedAt,
      }, { onConflict: "ride_id,member_id" });
      if (error) throw error;
    },

    async setMemberAvatar(memberId, avatarPath) {
      const { data, error } = await supabase.from("ride_members")
        .update({ avatar_path: avatarPath }).eq("id", memberId).select()
        .single();
      if (error) throw error;
      return mapMember(data);
    },

    async listEvents(rideId) {
      const { data, error } = await supabase.from("ride_events").select().eq(
        "ride_id",
        rideId,
      );
      if (error) throw error;
      return (data ?? []).map((row: Record<string, unknown>) => ({
        id: row.id as string,
        rideId: row.ride_id as string,
        memberId: row.member_id as string,
        type: row.type as string,
        status: row.resolved_at
          ? "resolved"
          : row.acknowledged_at
          ? "acknowledged"
          : "open",
        createdAt: row.created_at as string,
      }));
    },

    async getActiveRoute(rideId) {
      const ride = await this.getRideById(rideId);
      if (!ride || ride.activeRouteVersion == null) return null;
      const { data, error } = await supabase
        .from("ride_routes")
        .select()
        .eq("ride_id", rideId)
        .eq("version", ride.activeRouteVersion)
        .maybeSingle();
      if (error) throw error;
      return data ? mapRoute(data) : null;
    },

    async selectRoute(input) {
      const { data, error } = await supabase
        .rpc("ride_api_v2_select_route", {
          p_ride_id: input.rideId,
          p_user_id: input.createdBy,
          p_route_token: input.routeToken,
          p_encoded_polyline: input.encodedPolyline,
          p_distance_m: input.distanceM,
          p_duration_s: input.durationS,
        })
        .single();
      if (error) throw error;
      return mapRoute(data);
    },

    async startRide(rideId, userId) {
      const { data, error } = await supabase
        .rpc("ride_api_v2_start_ride", { p_ride_id: rideId, p_user_id: userId })
        .single();
      if (error) throw error;
      return mapRide(data);
    },

    async endRide(rideId, userId) {
      const { data, error } = await supabase
        .rpc("ride_api_v2_end_ride", { p_ride_id: rideId, p_user_id: userId })
        .single();
      if (error) throw error;
      return mapRide(data);
    },

    async leaveRide(rideId, userId) {
      const { error } = await supabase.rpc("ride_api_v2_leave_ride", {
        p_ride_id: rideId,
        p_user_id: userId,
      });
      if (error) throw error;
    },

    searchPlaces: (input, sessionToken) =>
      searchPlaces(input, sessionToken, googleApiKey),
    getPlaceDetails: (placeId, sessionToken) =>
      getPlace(placeId, sessionToken, googleApiKey),
    computeRouteCandidates: (origin, destination, travelMode) =>
      computeRouteCandidates(origin, destination, travelMode, googleApiKey),
  };
}
