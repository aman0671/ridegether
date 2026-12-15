import {
  computeFastestRouteSummary,
  computeRouteCandidates,
  type FastestRouteSummary,
  getPlace,
  type LatLng,
  type PlaceDetails,
  type PlaceSearchBias,
  type PlaceSuggestion,
  type RouteCandidate,
  searchPlaces,
  searchPlacesAlongRoute,
  type TravelMode,
} from "./route_helpers.ts";
import {
  canonicalizeIntegrityRequestV1,
  formatCoordinate,
  integrityMode,
  sha256Hex,
  verifyIntegrity,
} from "./integrity.ts";
import {
  type IdentityCleanupDeps,
  type PendingIdentityCleanup,
  processPendingIdentityCleanup as runPendingIdentityCleanup,
} from "./identity_cleanup.ts";
import { logSecurityEvent } from "./security_log.ts";

export type RideStatus = "waiting" | "active" | "ended";
export type MemberRole = "leader" | "rider";
export type RouteProgressStatus = "en_route" | "waiting";

export interface RouteStopPlan {
  category: "fuel" | "food" | "rest" | "meetup" | "sightseeing" | "other";
  dwellS: number;
  notes: string;
}

export type RouteProposalPlace = PlaceDetails & Partial<RouteStopPlan>;

export interface RouteProposalRecord {
  proposalId: string;
  rideId: string;
  proposerMemberId: string;
  proposerName: string;
  baseRouteVersion: number;
  kind: "destination" | "along_route_stop";
  place: RouteProposalPlace;
  status: "pending" | "approved" | "rejected" | "expired" | "cancelled";
  createdAt: string;
  expiresAt: string;
  resolvedAt: string | null;
  resolutionReason: string | null;
  appliedRouteVersion: number | null;
}
export interface RouteProposalInput {
  rideId: string;
  userId: string;
  proposalId: string;
  expectedRouteVersion: number;
  kind: RouteProposalRecord["kind"];
  place: PlaceDetails;
  stopPlan?: RouteStopPlan | null;
}
export type RouteProposalApprovalInput = ActiveRouteReplacementInput & {
  proposalId: string;
  waypointEtasS?: Array<number | null>;
};

export interface RideRouteProgressRecord {
  routeVersion: number;
  nextStopIndex: number;
  status: RouteProgressStatus;
  arrivedMemberIds: string[];
  minimumDepartureAt?: string;
  waitingSince?: string;
  stopStates?: Array<
    {
      stopIndex: number;
      status: string;
      waitingStartedAt: string | null;
      endedAt: string | null;
    }
  >;
}

export interface UpdateRouteProgressInput {
  rideId: string;
  userId: string;
  routeVersion: number;
  stopIndex: number;
  action: "arrive" | "resume" | "skip";
  operationId: string;
  requestHash: string;
}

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
  leftAt: string | null;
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
  waypoints?: RouteStop[];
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
  payload: Record<string, unknown>;
  latitude: number | null;
  longitude: number | null;
  accuracyM: number | null;
  routeProgressM: number | null;
  routeVersion: number | null;
  createdAt: string;
  updatedAt: string;
  acknowledgedAt: string | null;
  acknowledgedByMemberId: string | null;
  resolvedAt: string | null;
  resolvedByMemberId: string | null;
}

export interface RideEventAcknowledgementRecord {
  eventId: string;
  memberId: string;
  acknowledgedAt: string;
}

export interface SosRouteSummary extends FastestRouteSummary {
  eventId: string;
  sosLocationRecordedAt: string;
  receiverLocationRecordedAt: string;
  calculatedAt: string;
}

export interface CreateRideEventInput {
  id: string;
  rideId: string;
  memberId: string;
  type: "sos" | "talk";
  payload: Record<string, unknown>;
  latitude: number | null;
  longitude: number | null;
  accuracyM: number | null;
  routeProgressM: number | null;
  routeVersion: number | null;
}

/** Read/foundation-only for now — no trial-mutation path exists yet. */
export interface EntitlementRecord {
  userId: string;
  plan: "free" | "trial" | "premium";
  trialStartedAt: string | null;
  trialExpiresAt: string | null;
  trialConsumed: boolean;
  entitlementSource: string;
  entitlementValidUntil: string | null;
}

export class RideApiError extends Error {
  constructor(
    public readonly code: string,
    public readonly retryAfterSeconds?: number,
  ) {
    super(code);
  }
}

export interface AuthContext {
  userId: string;
}

export interface CreateRideInput {
  operationId: string;
  requestHash: string;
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
  selectedRoute: RouteCandidate | null;
}

export interface CreateOperationRecord {
  operationId: string;
  status: "pending" | "succeeded" | "failed";
  rideId: string | null;
  memberId: string | null;
  ride: RideRecord | null;
  member: RideMemberRecord | null;
  activeRoute?: RideRouteRecord | null;
}

export type ClientOperationType = "create" | "join" | "start";

export interface ClientOperationRecord extends CreateOperationRecord {
  operationType: ClientOperationType;
  requestHash: string;
  errorCode: string | null;
}

export interface JoinOperationInput {
  operationId: string;
  requestHash: string;
  userId: string;
  code: string;
  displayName: string;
}

export interface StartOperationInput {
  operationId: string;
  requestHash: string;
  userId: string;
  rideId: string;
}

export interface UpdateRideDetailsInput {
  rideId: string;
  originPlaceId: string | null;
  originName: string;
  originLat: number;
  originLng: number;
  destinationPlaceId: string | null;
  destinationName: string;
  destinationLat: number;
  destinationLng: number;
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
  waypoints?: RouteStop[];
  expectedRouteVersion?: number;
}

export interface ActiveRouteReplacementInput {
  rideId: string;
  userId: string;
  expectedRouteVersion: number;
  expectedStopIndex?: number;
  operationId: string;
  requestHash: string;
  origin: PlaceDetails;
  destination: PlaceDetails;
  travelMode: TravelMode;
  waypoints: RouteStop[];
  candidate: RouteCandidate;
}

export interface ActiveRouteReplacementRecord {
  route: RideRouteRecord;
  createdBy: string;
  requestHash: string;
}

/** Backend-storage + Google-API contract the action handlers depend on. Real
 * production wiring lives in `createSupabaseRideApiDeps` below; tests inject an
 * in-memory fake implementing the same interface. */
export interface RideApiDeps {
  routeCandidateProofSecret?: string;
  proposeRoute(input: RouteProposalInput): Promise<RouteProposalRecord>;
  listRouteProposals(
    rideId: string,
    userId: string,
  ): Promise<RouteProposalRecord[]>;
  getRouteProposal(
    rideId: string,
    proposalId: string,
  ): Promise<RouteProposalRecord | null>;
  resolveRouteProposal(
    rideId: string,
    userId: string,
    proposalId: string,
    action: "reject" | "cancel",
  ): Promise<RouteProposalRecord>;
  approveRouteProposal(
    input: RouteProposalApprovalInput,
  ): Promise<{ proposal: RouteProposalRecord; activeRoute: RideRouteRecord }>;
  createRide(
    input: CreateRideInput,
  ): Promise<{
    ride: RideRecord;
    member: RideMemberRecord;
    activeRoute: RideRouteRecord | null;
  }>;
  getCreateOperation(
    userId: string,
    operationId: string,
  ): Promise<CreateOperationRecord | null>;
  getClientOperation(
    userId: string,
    operationId: string,
    operationType: ClientOperationType,
  ): Promise<ClientOperationRecord | null>;
  joinWithOperation(input: JoinOperationInput): Promise<{
    ride: RideRecord;
    member: RideMemberRecord;
  }>;
  startWithOperation(input: StartOperationInput): Promise<RideRecord>;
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
  listEventAcknowledgements(
    rideId: string,
  ): Promise<RideEventAcknowledgementRecord[]>;
  getEvent(rideId: string, eventId: string): Promise<RideEventRecord | null>;
  createEvent(input: CreateRideEventInput): Promise<RideEventRecord>;
  upsertEventAcknowledgement(
    eventId: string,
    memberId: string,
    acknowledgedAt: string,
  ): Promise<RideEventAcknowledgementRecord>;
  resolveEvent(eventId: string, memberId: string): Promise<RideEventRecord>;
  getActiveRoute(
    rideId: string,
    version?: number | null,
  ): Promise<RideRouteRecord | null>;
  getRouteProgress(
    rideId: string,
    routeVersion: number,
  ): Promise<RideRouteProgressRecord | null>;
  getRouteProgressSnapshot(
    rideId: string,
  ): Promise<RideRouteProgressRecord | null>;
  updateRouteProgress(
    input: UpdateRouteProgressInput,
  ): Promise<RideRouteProgressRecord>;
  selectRoute(
    input: Omit<InsertRideRouteInput, "version">,
  ): Promise<RideRouteRecord>;
  getActiveRouteReplacement(
    rideId: string,
    operationId: string,
  ): Promise<ActiveRouteReplacementRecord | null>;
  replaceActiveRoute(
    input: ActiveRouteReplacementInput,
  ): Promise<RideRouteRecord>;
  setTravelMode(
    rideId: string,
    travelMode: TravelMode,
  ): Promise<RideRecord | null>;
  updateRideDetails(
    input: UpdateRideDetailsInput,
  ): Promise<RideRecord | null>;
  startRide(rideId: string, userId: string): Promise<RideRecord>;
  endRide(rideId: string, userId: string): Promise<{
    ride: RideRecord;
    cleanupUserIds: string[];
  }>;
  leaveRide(rideId: string, userId: string): Promise<void>;
  deleteAccount(userId: string, endLedRides: boolean): Promise<{
    cleanupUserIds: string[];
  }>;
  processPendingIdentityCleanup(
    userIds: string[],
  ): Promise<"complete" | "pending">;
  searchPlaces(
    input: string,
    sessionToken: string,
    bias?: PlaceSearchBias,
  ): Promise<PlaceSuggestion[]>;
  getPlaceDetails(placeId: string, sessionToken: string): Promise<PlaceDetails>;
  searchPlacesAlongRoute(
    input: string,
    encodedPolyline: string,
    origin: LatLng,
  ): Promise<PlaceDetails[]>;
  computeRouteCandidates(
    origin: PlaceDetails,
    destination: PlaceDetails,
    travelMode: TravelMode,
    waypoints?: PlaceDetails[],
  ): Promise<RouteCandidate[]>;
  computeFastestRouteSummary(
    origin: LatLng,
    destination: LatLng,
    travelMode: TravelMode,
  ): Promise<FastestRouteSummary>;
  currentTimeIso(): string;
  /** Atomic fixed-window check; `scopeId` is a ride id or null for user-only limits. */
  checkRateLimit(
    subject: string,
    action: string,
    scopeId: string | null,
    windowSeconds: number,
    maxCount: number,
  ): Promise<{ allowed: boolean; retryAfterSeconds: number }>;
  getCachedSosRouteSummary(
    eventId: string,
    memberId: string,
    maxAgeSeconds: number,
  ): Promise<SosRouteSummary | null>;
  cacheSosRouteSummary(
    eventId: string,
    memberId: string,
    summary: SosRouteSummary,
  ): Promise<void>;
  /** Lazily creates a default `free` row on first read. */
  getOrCreateEntitlement(userId: string): Promise<EntitlementRecord>;
}

type RateLimitWindow = { windowSeconds: number; maxCount: number };

/** Server-chosen per-action rate limits. Never derive the action key from
 * client input. `ride_lookup` is shared by `preview` and `join` so a client
 * can't dodge the limit by alternating between them. */
const RATE_LIMITS: Record<string, RateLimitWindow[]> = {
  route_proposal: [{ windowSeconds: 60, maxCount: 6 }, {
    windowSeconds: 3600,
    maxCount: 20,
  }],
  create: [{ windowSeconds: 3600, maxCount: 5 }],
  ride_lookup: [{ windowSeconds: 60, maxCount: 10 }],
  state: [{ windowSeconds: 60, maxCount: 30 }],
  route_progress: [
    { windowSeconds: 60, maxCount: 12 },
    { windowSeconds: 3600, maxCount: 120 },
  ],
  route_options: [
    { windowSeconds: 60, maxCount: 6 },
    { windowSeconds: 3600, maxCount: 30 },
  ],
  select_route: [{ windowSeconds: 60, maxCount: 10 }],
  active_route_replace: [{ windowSeconds: 60, maxCount: 6 }],
  location: [{ windowSeconds: 60, maxCount: 30 }],
  chat_message: [{ windowSeconds: 60, maxCount: 20 }],
  acknowledge_event: [{ windowSeconds: 60, maxCount: 20 }],
  resolve_event: [{ windowSeconds: 60, maxCount: 20 }],
  place_search: [
    { windowSeconds: 10, maxCount: 15 },
    { windowSeconds: 60, maxCount: 60 },
  ],
  along_route_search: [
    { windowSeconds: 60, maxCount: 6 },
    { windowSeconds: 3600, maxCount: 30 },
  ],
  place_details: [
    { windowSeconds: 10, maxCount: 5 },
    { windowSeconds: 60, maxCount: 30 },
  ],
  entitlement_state: [{ windowSeconds: 60, maxCount: 10 }],
};

async function enforceRateLimit(
  deps: RideApiDeps,
  userId: string,
  action: keyof typeof RATE_LIMITS,
  scopeId: string | null = null,
): Promise<void> {
  const windows = RATE_LIMITS[action];
  let worstRetryAfter = 0;
  let limited = false;
  for (const window of windows) {
    const result = await deps.checkRateLimit(
      `user:${userId}`,
      action,
      scopeId,
      window.windowSeconds,
      window.maxCount,
    );
    if (!result.allowed) {
      limited = true;
      worstRetryAfter = Math.max(worstRetryAfter, result.retryAfterSeconds);
    }
  }
  if (limited) {
    logSecurityEvent("rate_limit_exceeded", {
      action,
      actorUserId: userId,
      scopeId: scopeId ?? undefined,
      retryAfterSeconds: worstRetryAfter,
    });
    throw new RideApiError("rate_limited", worstRetryAfter);
  }
}

function asNonEmptyString(value: unknown): string | null {
  return typeof value === "string" && value.trim().length > 0
    ? value.trim()
    : null;
}

function asOperationId(value: unknown): string | null {
  if (typeof value !== "string") return null;
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
      .test(value)
    ? value
    : null;
}

function safeErrorClass(error: unknown): string {
  if (error && typeof error === "object" && "name" in error) {
    const name = String(error.name).trim();
    if (name) return name.slice(0, 80);
  }
  return "UnknownError";
}

const eventIdPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const messagePresets = new Map<string, { text: string; category: string }>([
  ["slow_down", { text: "Slow down", category: "normal" }],
  ["stopping", { text: "I am stopping", category: "normal" }],
  ["break_5", { text: "Break - 5 minutes", category: "break" }],
  ["break_10", { text: "Break - 10 minutes", category: "break" }],
  ["fuel_stop", { text: "Fuel stop", category: "break" }],
  ["restroom_stop", { text: "Restroom stop", category: "break" }],
  ["food_water", { text: "Food/water stop", category: "break" }],
  ["mechanical_issue", { text: "Mechanical issue", category: "normal" }],
  ["all_good", { text: "All good", category: "normal" }],
  ["call_when_safe", { text: "Call me when safe", category: "normal" }],
]);

function parseEventPayload(
  type: "sos" | "talk",
  raw: unknown,
): Record<string, unknown> {
  const payload = raw && typeof raw === "object"
    ? raw as Record<string, unknown>
    : {};
  if (type === "sos") return { severity: "urgent" };

  const presetCode = asNonEmptyString(payload.presetCode);
  const rawText = typeof payload.text === "string" ? payload.text.trim() : "";
  if ((presetCode ? 1 : 0) + (rawText ? 1 : 0) !== 1) {
    throw new RideApiError("message_required");
  }
  if (presetCode) {
    const preset = messagePresets.get(presetCode);
    if (!preset) throw new RideApiError("invalid_message_preset");
    return { presetCode, text: preset.text, category: preset.category };
  }
  // deno-lint-ignore no-control-regex -- control characters are rejected intentionally.
  if ([...rawText].length > 120 || /[\u0000-\u001f\u007f]/u.test(rawText)) {
    throw new RideApiError("invalid_message");
  }
  return { text: rawText, category: "normal" };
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

const MAX_ROUTE_WAYPOINTS = 8;
const STOP_CATEGORIES = [
  "fuel",
  "food",
  "rest",
  "meetup",
  "sightseeing",
  "other",
] as const;
export type RouteStop = PlaceDetails & {
  stopType?: "planned_stop" | "along_route_stop";
  category?: typeof STOP_CATEGORIES[number];
  dwellS?: number;
  notes?: string;
  etaS?: number;
};

export function deriveWaypointEtasS<T extends PlaceDetails>(
  waypoints: readonly T[],
  candidate: RouteCandidate,
): Array<number | null> {
  const legs = candidate.legDurationsS;
  if (!legs || legs.length !== waypoints.length + 1) {
    return waypoints.map(() => null);
  }
  let elapsedS = 0;
  return waypoints.map((stop, index) => {
    elapsedS += legs[index];
    const arrivalS = elapsedS;
    elapsedS += (stop as RouteStop).dwellS ?? 0;
    return arrivalS <= 604800 ? arrivalS : null;
  });
}

function withWaypointEtasS(
  waypoints: RouteStop[],
  candidate: RouteCandidate,
): RouteStop[] {
  const etas = deriveWaypointEtasS(waypoints, candidate);
  return waypoints.map((waypoint, index) => {
    const clean = { ...waypoint };
    delete clean.etaS;
    return etas[index] === null ? clean : { ...clean, etaS: etas[index]! };
  });
}

function parseRouteWaypoints(value: unknown): RouteStop[] {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value) || value.length > MAX_ROUTE_WAYPOINTS) {
    throw new RideApiError("invalid_waypoints");
  }
  return value.map((item) => {
    if (!item || typeof item !== "object") {
      throw new RideApiError("invalid_waypoints");
    }
    const waypoint = item as Record<string, unknown>;
    const placeId = asNonEmptyString(waypoint.placeId);
    const name = asNonEmptyString(waypoint.name);
    const lat = waypoint.lat;
    const lng = waypoint.lng;
    if (
      !placeId || [...placeId].length > 256 || !name ||
      [...name].length > 120 ||
      typeof lat !== "number" || typeof lng !== "number" ||
      !validCoordinate(lat, -90, 90) || !validCoordinate(lng, -180, 180)
    ) throw new RideApiError("invalid_waypoints");
    const metadata: Omit<RouteStop, keyof PlaceDetails> = {};
    if (
      Object.keys(waypoint).some((key) =>
        ![
          "placeId",
          "name",
          "lat",
          "lng",
          "stopType",
          "category",
          "dwellS",
          "notes",
          "etaS",
        ].includes(key)
      )
    ) throw new RideApiError("invalid_waypoints");
    if (Object.hasOwn(waypoint, "stopType")) {
      if (
        waypoint.stopType !== "planned_stop" &&
        waypoint.stopType !== "along_route_stop"
      ) throw new RideApiError("invalid_waypoints");
      metadata.stopType = waypoint.stopType;
    }
    if (Object.hasOwn(waypoint, "category")) {
      if (
        typeof waypoint.category !== "string" ||
        !STOP_CATEGORIES.some((category) => category === waypoint.category)
      ) throw new RideApiError("invalid_waypoints");
      metadata.category = waypoint.category as RouteStop["category"];
    }
    if (Object.hasOwn(waypoint, "dwellS")) {
      if (
        typeof waypoint.dwellS !== "number" ||
        !Number.isInteger(waypoint.dwellS) || waypoint.dwellS < 0 ||
        waypoint.dwellS > 7200
      ) throw new RideApiError("invalid_waypoints");
      metadata.dwellS = waypoint.dwellS;
    }
    if (Object.hasOwn(waypoint, "notes")) {
      if (
        typeof waypoint.notes !== "string" || [...waypoint.notes].length > 160
      ) throw new RideApiError("invalid_waypoints");
      metadata.notes = waypoint.notes;
    }
    if (Object.hasOwn(waypoint, "etaS")) {
      if (
        typeof waypoint.etaS !== "number" ||
        !Number.isInteger(waypoint.etaS) || waypoint.etaS < 0 ||
        waypoint.etaS > 604800
      ) throw new RideApiError("invalid_waypoints");
      metadata.etaS = waypoint.etaS;
    }
    return { placeId, name, lat, lng, ...metadata };
  });
}

type ActiveCandidateContext = {
  userId: string;
  rideId: string;
  proposalId?: string;
  expectedRouteVersion: number;
  origin: PlaceDetails;
  destination: PlaceDetails;
  travelMode: TravelMode;
  waypoints: RouteStop[];
};

function proofContext(context: ActiveCandidateContext) {
  const place = (value: PlaceDetails) => [
    value.placeId,
    value.name.trim(),
    value.lat,
    value.lng,
  ];
  return [
    context.userId,
    context.rideId,
    context.expectedRouteVersion,
    place(context.origin),
    place(context.destination),
    context.travelMode,
    context.waypoints.map((stop) => [
      ...place(stop),
      stop.stopType ?? "planned_stop",
      stop.category ?? "other",
      stop.dwellS ?? 0,
      stop.notes ?? "",
      stop.etaS ?? null,
    ]),
    ...(context.proposalId === undefined ? [] : [context.proposalId]),
  ];
}

function base64Url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-")
    .replaceAll("/", "_").replaceAll("=", "");
}

function decodeBase64Url(value: string): Uint8Array<ArrayBuffer> {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) throw new Error("invalid encoding");
  const decoded = atob(
    value.replaceAll("-", "+").replaceAll("_", "/") +
      "=".repeat((4 - value.length % 4) % 4),
  );
  const bytes = Uint8Array.from(
    decoded,
    (character) => character.charCodeAt(0),
  );
  if (base64Url(bytes) !== value) throw new Error("invalid encoding");
  return bytes;
}

function proofStopIndexHint(proof: unknown): number | undefined {
  try {
    if (typeof proof !== "string" || proof.length > 4096) return undefined;
    const parts = proof.split(".");
    if (parts.length !== 2) return undefined;
    const payload = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(
      decodeBase64Url(parts[0]),
    ));
    return Number.isInteger(payload.expectedStopIndex) &&
        payload.expectedStopIndex >= 0 && payload.expectedStopIndex <= 8
      ? payload.expectedStopIndex
      : undefined;
  } catch {
    return undefined;
  }
}

async function candidateProofKey(secret?: string): Promise<CryptoKey | null> {
  if (!secret || secret.length !== 43) return null;
  try {
    const bytes = decodeBase64Url(secret);
    if (bytes.length !== 32) return null;
    return await crypto.subtle.importKey(
      "raw",
      bytes,
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["sign", "verify"],
    );
  } catch {
    return null;
  }
}

function candidateProofMessage(
  context: ActiveCandidateContext,
  candidate: RouteCandidate,
  payload: string,
): Uint8Array<ArrayBuffer> {
  return new TextEncoder().encode(JSON.stringify([
    "active-route-candidate-v1",
    proofContext(context),
    [
      candidate.routeToken,
      candidate.encodedPolyline,
      candidate.distanceM,
      candidate.durationS,
    ],
    payload,
  ]));
}

async function issueCandidateProof(
  key: CryptoKey,
  context: ActiveCandidateContext,
  candidate: RouteCandidate,
  now: number,
  expectedStopIndex?: number,
): Promise<string> {
  const payload = base64Url(new TextEncoder().encode(JSON.stringify({
    expiresAt: now + 5 * 60 * 1000,
    legDurationsS: candidate.legDurationsS ?? null,
    ...(expectedStopIndex === undefined ? {} : { expectedStopIndex }),
  })));
  const signature = await crypto.subtle.sign(
    "HMAC",
    key,
    candidateProofMessage(context, candidate, payload),
  );
  return `${payload}.${base64Url(new Uint8Array(signature))}`;
}

async function verifyCandidateProof(
  secret: string | undefined,
  proof: unknown,
  context: ActiveCandidateContext,
  candidate: RouteCandidate,
  rawCandidate: Record<string, unknown>,
  now: number,
): Promise<{ candidate: RouteCandidate; expectedStopIndex?: number } | null> {
  try {
    if (typeof proof !== "string" || proof.length > 4096) return null;
    const parts = proof.split(".");
    if (parts.length !== 2) return null;
    const key = await candidateProofKey(secret);
    if (
      !key || !await crypto.subtle.verify(
        "HMAC",
        key,
        decodeBase64Url(parts[1]),
        candidateProofMessage(context, candidate, parts[0]),
      )
    ) return null;
    const payload = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(
      decodeBase64Url(parts[0]),
    ));
    if (
      !Number.isSafeInteger(payload.expiresAt) || !Number.isFinite(now) ||
      payload.expiresAt <= now || payload.expiresAt > now + 5 * 60 * 1000 ||
      (payload.expectedStopIndex !== undefined &&
        (!Number.isInteger(payload.expectedStopIndex) ||
          payload.expectedStopIndex < 0 || payload.expectedStopIndex > 8)) ||
      (Object.hasOwn(rawCandidate, "legDurationsS") &&
        JSON.stringify(rawCandidate.legDurationsS) !==
          JSON.stringify(payload.legDurationsS)) ||
      (payload.legDurationsS !== null &&
        (!Array.isArray(payload.legDurationsS) ||
          payload.legDurationsS.length !== context.waypoints.length + 1 ||
          !payload.legDurationsS.every((duration: unknown) =>
            typeof duration === "number" && Number.isSafeInteger(duration) &&
            duration >= 0
          )))
    ) return null;
    return {
      candidate: {
        ...candidate,
        ...(payload.legDurationsS === null
          ? {}
          : { legDurationsS: payload.legDurationsS }),
      },
      ...(payload.expectedStopIndex === undefined
        ? {}
        : { expectedStopIndex: payload.expectedStopIndex }),
    };
  } catch {
    return null;
  }
}

function asRouteCandidate(value: unknown): RouteCandidate | null {
  if (!value || typeof value !== "object") return null;
  const candidate = value as Record<string, unknown>;
  return typeof candidate.routeToken === "string" &&
      candidate.routeToken.length > 0 &&
      typeof candidate.encodedPolyline === "string" &&
      candidate.encodedPolyline.length > 0 &&
      typeof candidate.distanceM === "number" &&
      Number.isInteger(candidate.distanceM) && candidate.distanceM > 0 &&
      typeof candidate.durationS === "number" &&
      Number.isInteger(candidate.durationS) && candidate.durationS > 0
    ? {
      routeToken: candidate.routeToken,
      encodedPolyline: candidate.encodedPolyline,
      distanceM: candidate.distanceM,
      durationS: candidate.durationS,
    }
    : null;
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
  const [
    members,
    locations,
    events,
    acknowledgements,
    activeRoute,
    routeProgress,
    routeProposals,
  ] = await Promise.all([
    deps.listMembers(ride.id),
    deps.listLatestLocations(ride.id),
    deps.listEvents(ride.id),
    deps.listEventAcknowledgements(ride.id),
    deps.getActiveRoute(ride.id, ride.activeRouteVersion),
    ride.activeRouteVersion == null
      ? Promise.resolve(null)
      : deps.getRouteProgress(ride.id, ride.activeRouteVersion),
    deps.listRouteProposals(ride.id, member.userId),
  ]);
  const acknowledgementsByEvent = new Map<
    string,
    RideEventAcknowledgementRecord[]
  >();
  for (const acknowledgement of acknowledgements) {
    const eventAcknowledgements =
      acknowledgementsByEvent.get(acknowledgement.eventId) ?? [];
    eventAcknowledgements.push(acknowledgement);
    acknowledgementsByEvent.set(acknowledgement.eventId, eventAcknowledgements);
  }
  return {
    ride: { ...ride, ...(routeProposals.length ? { routeProposals } : {}) },
    activeRoute,
    routeProgress,
    members,
    locations,
    events: events.map((event) => ({
      ...event,
      acknowledgements: acknowledgementsByEvent.get(event.id) ?? [],
    })),
    myMemberId: member.id,
  };
}

async function handleCreate(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const operationId = asOperationId(body.operationId);
  if (!operationId) throw new RideApiError("invalid_operation_id");
  const existingOperation = await deps.getCreateOperation(
    auth.userId,
    operationId,
  );
  if (!existingOperation) {
    await enforceRateLimit(deps, auth.userId, "create");
  }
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

  const travelMode = body.travelMode ?? "TWO_WHEELER";
  if (travelMode !== "DRIVE" && travelMode !== "TWO_WHEELER") {
    throw new RideApiError("invalid_travel_mode");
  }
  const selectedRoute = body.selectedRoute == null
    ? null
    : asRouteCandidate(body.selectedRoute);
  if (body.selectedRoute != null && selectedRoute == null) {
    throw new RideApiError("route_candidate_required");
  }

  // Phase 6 (observe-only, temporary proof point for the reusable Integrity
  // pipeline): never affects whether ride creation succeeds. The expected
  // hash is recomputed here from our own server-verified data — a client-
  // supplied hash is never trusted directly. `integrityMode()` only decides
  // whether a future enforce branch would act on the verdict; there is none
  // yet, so this always just observes and logs.
  const canonical = canonicalizeIntegrityRequestV1("create", auth.userId, {
    operationId,
    displayName,
    name: asNonEmptyString(body.name) ?? "",
    originPlaceId: asNonEmptyString(body.originPlaceId) ?? "",
    originName,
    originLat: formatCoordinate(originLat),
    originLng: formatCoordinate(originLng),
    destinationPlaceId: asNonEmptyString(body.destinationPlaceId) ?? "",
    destinationName,
    destinationLat: formatCoordinate(destinationLat),
    destinationLng: formatCoordinate(destinationLng),
    travelMode: String(travelMode),
    behindThresholdM: String(behindThresholdM),
    selectedRouteToken: selectedRoute?.routeToken ?? "",
    selectedRoutePolyline: selectedRoute?.encodedPolyline ?? "",
    selectedRouteDistanceM: String(selectedRoute?.distanceM ?? ""),
    selectedRouteDurationS: String(selectedRoute?.durationS ?? ""),
  });
  const expectedRequestHash = await sha256Hex(canonical);
  try {
    const verdict = await verifyIntegrity({
      integrityToken: body.integrityToken,
      expectedRequestHash,
    });
    if (!verdict.trusted) {
      logSecurityEvent("integrity_failed", {
        action: "create",
        actorUserId: auth.userId,
        reason: verdict.reason,
        mode: integrityMode(),
      });
    }
  } catch {
    logSecurityEvent("integrity_failed", {
      action: "create",
      actorUserId: auth.userId,
      reason: "verification_error",
      mode: integrityMode(),
    });
  }

  const created = await deps.createRide({
    operationId,
    requestHash: expectedRequestHash,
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
    travelMode,
    behindThresholdM,
    selectedRoute,
  });

  return {
    ride: created.ride,
    member: created.member,
    ...(created.activeRoute ? { activeRoute: created.activeRoute } : {}),
  };
}

async function handleCreateOperationState(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const operationId = asOperationId(body.operationId);
  if (!operationId) throw new RideApiError("invalid_operation_id");
  await enforceRateLimit(deps, auth.userId, "state");
  const operation = await deps.getCreateOperation(auth.userId, operationId);
  if (!operation) throw new RideApiError("operation_not_found");
  return {
    operationId: operation.operationId,
    status: operation.status,
    rideId: operation.rideId,
    memberId: operation.memberId,
    resultAvailable: operation.ride != null && operation.member != null,
    ...(operation.ride && operation.member
      ? { ride: operation.ride, member: operation.member }
      : {}),
  };
}

async function handlePreview(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  await enforceRateLimit(deps, auth.userId, "ride_lookup");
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
  await enforceRateLimit(deps, auth.userId, "ride_lookup");
  const code = normalizeRideCode(body.code);
  if (!code) throw new RideApiError("ride_not_found");
  const ride = await deps.getRideByCode(code);
  if (!ride || ride.status === "ended") {
    throw new RideApiError("ride_not_found");
  }

  const operationId = body.operationId == null
    ? null
    : asOperationId(body.operationId);
  if (body.operationId != null && !operationId) {
    throw new RideApiError("invalid_operation_id");
  }
  if (operationId) {
    const displayName = asNonEmptyString(body.displayName);
    if (!displayName) throw new RideApiError("display_name_required");
    const requestHash = await sha256Hex(
      JSON.stringify({ operationType: "join", code, displayName }),
    );
    const joined = await deps.joinWithOperation({
      operationId,
      requestHash,
      userId: auth.userId,
      code,
      displayName,
    });
    return buildStatePayload(deps, joined.ride, joined.member);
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

async function handleOperationState(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const operationId = asOperationId(body.operationId);
  const operationType = body.operationType;
  if (!operationId) throw new RideApiError("invalid_operation_id");
  if (
    operationType !== "create" && operationType !== "join" &&
    operationType !== "start"
  ) {
    throw new RideApiError("invalid_operation_type");
  }
  await enforceRateLimit(deps, auth.userId, "state");
  const operation = await deps.getClientOperation(
    auth.userId,
    operationId,
    operationType,
  );
  if (!operation) throw new RideApiError("operation_not_found");
  return {
    operationId: operation.operationId,
    operationType: operation.operationType,
    status: operation.status,
    rideId: operation.rideId,
    memberId: operation.memberId,
    errorCode: operation.errorCode,
    resultAvailable: operation.ride != null,
    ...(operation.ride ? { ride: operation.ride } : {}),
    ...(operation.member ? { member: operation.member } : {}),
    ...(operation.activeRoute ? { activeRoute: operation.activeRoute } : {}),
  };
}

async function handleState(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  await enforceRateLimit(deps, auth.userId, "state", rideId);
  const ride = await requireRide(deps, rideId);
  const member = await requireMember(deps, ride.id, auth.userId);
  return buildStatePayload(deps, ride, member);
}

async function handleUpdateRouteProgress(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  const operationId = asOperationId(body.operationId);
  const routeVersion = body.routeVersion;
  const stopIndex = body.stopIndex;
  const action = body.progressAction;
  if (
    !rideId || !operationId ||
    !Number.isInteger(routeVersion) || (routeVersion as number) < 1 ||
    !Number.isInteger(stopIndex) || (stopIndex as number) < 0 ||
    (action !== "arrive" && action !== "resume" && action !== "skip")
  ) throw new RideApiError("invalid_route_progress");

  await enforceRateLimit(deps, auth.userId, "route_progress", rideId);
  const ride = await requireRide(deps, rideId);
  await requireMember(deps, rideId, auth.userId);
  if (ride.status !== "active") throw new RideApiError("ride_not_active");
  if (ride.activeRouteVersion !== routeVersion) {
    throw new RideApiError("route_version_mismatch");
  }

  const requestHash = await sha256Hex(JSON.stringify({
    action: "route_progress",
    rideId,
    routeVersion,
    stopIndex,
    progressAction: action,
  }));
  const progress = await deps.updateRouteProgress({
    rideId,
    userId: auth.userId,
    routeVersion: routeVersion as number,
    stopIndex: stopIndex as number,
    action,
    operationId,
    requestHash,
  });
  return { progress };
}

async function handleRoutePreview(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  await enforceRateLimit(deps, auth.userId, "route_options");
  const originName = asNonEmptyString(body.originName);
  const destinationName = asNonEmptyString(body.destinationName);
  const originLat = Number(body.originLat);
  const originLng = Number(body.originLng);
  const destinationLat = Number(body.destinationLat);
  const destinationLng = Number(body.destinationLng);
  const travelMode = body.travelMode;
  if (
    !originName ||
    !destinationName ||
    !validCoordinate(originLat, -90, 90) ||
    !validCoordinate(originLng, -180, 180) ||
    !validCoordinate(destinationLat, -90, 90) ||
    !validCoordinate(destinationLng, -180, 180)
  ) {
    throw new RideApiError("invalid_ride_details");
  }
  if (travelMode !== "DRIVE" && travelMode !== "TWO_WHEELER") {
    throw new RideApiError("invalid_travel_mode");
  }
  const waypoints = parseRouteWaypoints(body.waypoints);
  const candidates = await deps.computeRouteCandidates(
    {
      placeId: asNonEmptyString(body.originPlaceId) ?? "",
      name: originName,
      lat: originLat,
      lng: originLng,
    },
    {
      placeId: asNonEmptyString(body.destinationPlaceId) ?? "",
      name: destinationName,
      lat: destinationLat,
      lng: destinationLng,
    },
    travelMode,
    waypoints,
  );
  return { candidates, waypoints };
}

function waitingRouteRevision(
  body: Record<string, unknown>,
  ride: RideRecord,
): number | undefined {
  if (!Object.hasOwn(body, "expectedRouteVersion")) return undefined;
  if (ride.status !== "waiting") {
    throw new RideApiError("active_route_change_not_enabled");
  }
  const expected = body.expectedRouteVersion;
  if (
    typeof expected !== "number" || !Number.isInteger(expected) ||
    expected < 1 || expected !== ride.activeRouteVersion
  ) {
    throw new RideApiError("route_version_mismatch");
  }
  return expected;
}

async function handleRouteOptions(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  await enforceRateLimit(deps, auth.userId, "route_options", rideId);
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);
  const expectedRouteVersion = waitingRouteRevision(body, ride);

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

  const activeRoute = await deps.getActiveRoute(rideId);
  const waypoints = Object.hasOwn(body, "waypoints")
    ? parseRouteWaypoints(body.waypoints)
    : activeRoute?.waypoints ?? [];
  const candidates = await deps.computeRouteCandidates(
    origin,
    destination,
    ride.travelMode,
    waypoints,
  );
  if (expectedRouteVersion !== undefined) {
    waitingRouteRevision(body, await requireRide(deps, rideId));
  }
  return {
    candidates,
    waypoints,
    ...(expectedRouteVersion === undefined
      ? {}
      : { baseRouteVersion: expectedRouteVersion }),
  };
}

async function handleActiveRouteOptions(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  await enforceRateLimit(deps, auth.userId, "route_options", rideId);
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);
  await requireMember(deps, rideId, auth.userId);
  if (ride.status !== "active") throw new RideApiError("ride_not_active");
  const baseRouteVersion = ride.activeRouteVersion;
  if (baseRouteVersion == null) throw new RideApiError("route_required");
  if (body.expectedRouteVersion !== baseRouteVersion) {
    throw new RideApiError("route_version_mismatch");
  }

  const { originLat, originLng } = body;
  if (
    typeof originLat !== "number" || typeof originLng !== "number" ||
    !validCoordinate(originLat, -90, 90) ||
    !validCoordinate(originLng, -180, 180)
  ) throw new RideApiError("invalid_ride_details");

  const origin: PlaceDetails = {
    placeId: "",
    name: "Current location",
    lat: originLat,
    lng: originLng,
  };
  let destination: PlaceDetails = {
    placeId: ride.destinationPlaceId ?? "",
    name: ride.destinationName,
    lat: ride.destinationLat,
    lng: ride.destinationLng,
  };
  let destinationLookup: { placeId: string; sessionToken: string } | null =
    null;
  if (
    Object.hasOwn(body, "destinationPlaceId") ||
    Object.hasOwn(body, "destinationSessionToken")
  ) {
    const placeId = asNonEmptyString(body.destinationPlaceId);
    const sessionToken = asNonEmptyString(body.destinationSessionToken);
    if (!placeId || !sessionToken) throw new RideApiError("place_required");
    destinationLookup = { placeId, sessionToken };
  }
  const currentRoute = await deps.getActiveRoute(rideId, baseRouteVersion);
  const waypoints = Object.hasOwn(body, "waypoints")
    ? parseRouteWaypoints(body.waypoints)
    : currentRoute?.waypoints ?? [];
  const stopSnapshotRequired = (currentRoute?.waypoints?.length ?? 0) > 0 ||
    waypoints.length > 0;
  const progress = await validatedRouteProgress(
    deps,
    rideId,
    baseRouteVersion,
    stopSnapshotRequired,
    body.expectedStopIndex,
  );
  if (destinationLookup) {
    destination = await deps.getPlaceDetails(
      destinationLookup.placeId,
      destinationLookup.sessionToken,
    );
  }
  const key = await candidateProofKey(deps.routeCandidateProofSecret);
  const now = Date.parse(deps.currentTimeIso());
  if (stopSnapshotRequired && (!key || !Number.isFinite(now))) {
    throw new RideApiError("route_proof_unavailable");
  }
  const candidates = await deps.computeRouteCandidates(
    origin,
    destination,
    ride.travelMode,
    waypoints,
  );
  await validatedRouteProgress(
    deps,
    rideId,
    baseRouteVersion,
    stopSnapshotRequired,
    progress?.nextStopIndex,
  );
  if (
    (await requireRide(deps, rideId)).activeRouteVersion !== baseRouteVersion
  ) {
    throw new RideApiError("route_version_mismatch");
  }
  const context = {
    userId: auth.userId,
    rideId,
    expectedRouteVersion: baseRouteVersion,
    origin,
    destination,
    travelMode: ride.travelMode,
    waypoints,
  };
  const signedCandidates = key && Number.isFinite(now)
    ? await Promise.all(candidates.map(async (candidate) => ({
      ...candidate,
      candidateProof: await issueCandidateProof(
        key,
        context,
        candidate,
        now,
        progress?.nextStopIndex,
      ),
    })))
    : candidates;
  return {
    baseRouteVersion,
    origin,
    destination,
    waypoints,
    candidates: signedCandidates,
  };
}

async function validatedRouteProgress(
  deps: RideApiDeps,
  rideId: string,
  routeVersion: number,
  required: boolean,
  expected: unknown,
): Promise<RideRouteProgressRecord | null> {
  const progress = await deps.getRouteProgressSnapshot(rideId);
  if (progress?.status === "waiting") throw new RideApiError("stop_waiting");
  if (!required && expected === undefined) return null;
  if (
    !Number.isInteger(expected) || (expected as number) < 0 ||
    (expected as number) > 8 || !progress ||
    progress.routeVersion !== routeVersion ||
    progress.nextStopIndex !== expected || progress.status !== "en_route"
  ) throw new RideApiError("stop_progress_changed");
  return progress;
}

async function handleReplaceActiveRoute(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  const operationId = asOperationId(body.operationId);
  const expectedRouteVersion = body.expectedRouteVersion;
  const originLat = body.originLat;
  const originLng = body.originLng;
  const rawCandidate = body.candidate as Record<string, unknown> | undefined;
  if (
    !rideId || !operationId || !Number.isInteger(expectedRouteVersion) ||
    (expectedRouteVersion as number) < 1 ||
    typeof originLat !== "number" || typeof originLng !== "number" ||
    !validCoordinate(originLat, -90, 90) ||
    !validCoordinate(originLng, -180, 180) || !rawCandidate
  ) throw new RideApiError("invalid_ride_details");

  const candidate: RouteCandidate = {
    routeToken: asNonEmptyString(rawCandidate.routeToken) ?? "",
    encodedPolyline: asNonEmptyString(rawCandidate.encodedPolyline) ?? "",
    distanceM: rawCandidate.distanceM as number,
    durationS: rawCandidate.durationS as number,
  };
  if (
    !candidate.routeToken || !candidate.encodedPolyline ||
    !Number.isInteger(candidate.distanceM) || candidate.distanceM <= 0 ||
    !Number.isInteger(candidate.durationS) || candidate.durationS <= 0
  ) throw new RideApiError("route_candidate_required");
  const baseRoute = await deps.getActiveRoute(
    rideId,
    expectedRouteVersion as number,
  );
  const waypoints = body.waypoints === undefined
    ? baseRoute?.waypoints ?? []
    : parseRouteWaypoints(body.waypoints);

  let destinationOverride: PlaceDetails | null = null;
  if (body.destination != null) {
    const rawDestination = body.destination as Record<string, unknown>;
    const placeId = rawDestination.placeId;
    const name = asNonEmptyString(rawDestination.name);
    const lat = rawDestination.lat;
    const lng = rawDestination.lng;
    if (
      typeof placeId !== "string" || !name ||
      typeof lat !== "number" || typeof lng !== "number" ||
      !validCoordinate(lat, -90, 90) || !validCoordinate(lng, -180, 180)
    ) throw new RideApiError("invalid_ride_details");
    destinationOverride = { placeId, name, lat, lng };
  }

  await enforceRateLimit(deps, auth.userId, "active_route_replace", rideId);
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);
  await requireMember(deps, rideId, auth.userId);
  if (ride.status !== "active") throw new RideApiError("ride_not_active");
  if (ride.activeRouteVersion == null) throw new RideApiError("route_required");

  const requestHash = await sha256Hex(JSON.stringify({
    action: "replace_active_route",
    rideId,
    expectedRouteVersion,
    originLat: formatCoordinate(originLat),
    originLng: formatCoordinate(originLng),
    destination: destinationOverride ?? {
      placeId: baseRoute
        ? baseRoute.destinationPlaceId ?? ""
        : ride.destinationPlaceId ?? "",
      name: baseRoute?.destinationName ?? ride.destinationName,
      lat: baseRoute?.destinationLat ?? ride.destinationLat,
      lng: baseRoute?.destinationLng ?? ride.destinationLng,
    },
    waypoints,
    candidate,
    ...(Object.hasOwn(rawCandidate, "candidateProof")
      ? {
        candidateProof: rawCandidate.candidateProof,
        exactOrigin: [originLat, originLng],
        ...(Object.hasOwn(rawCandidate, "legDurationsS")
          ? { candidateLegDurationsS: rawCandidate.legDurationsS }
          : {}),
      }
      : {}),
  }));
  const existing = await deps.getActiveRouteReplacement(rideId, operationId);
  if (existing) {
    if (
      existing.createdBy !== auth.userId ||
      existing.requestHash !== requestHash
    ) throw new RideApiError("operation_id_conflict");
    return { activeRoute: existing.route, replayed: true };
  }

  if (ride.activeRouteVersion !== expectedRouteVersion) {
    throw new RideApiError("route_version_mismatch");
  }
  const destination = destinationOverride ?? {
    placeId: ride.destinationPlaceId ?? "",
    name: ride.destinationName,
    lat: ride.destinationLat,
    lng: ride.destinationLng,
  };
  const origin: PlaceDetails = {
    placeId: "",
    name: "Current location",
    lat: originLat,
    lng: originLng,
  };
  const stopSnapshotRequired = (baseRoute?.waypoints?.length ?? 0) > 0 ||
    waypoints.length > 0;
  const proof = Object.hasOwn(rawCandidate, "candidateProof")
    ? await verifyCandidateProof(
      deps.routeCandidateProofSecret,
      rawCandidate.candidateProof,
      {
        userId: auth.userId,
        rideId,
        expectedRouteVersion: expectedRouteVersion as number,
        origin,
        destination,
        travelMode: ride.travelMode,
        waypoints,
      },
      candidate,
      rawCandidate,
      Date.parse(deps.currentTimeIso()),
    )
    : null;
  if (stopSnapshotRequired && proof?.expectedStopIndex === undefined) {
    throw new RideApiError("stop_progress_changed");
  }
  const verified = proof?.candidate ??
    (!Object.hasOwn(rawCandidate, "candidateProof")
      ? (await deps.computeRouteCandidates(
        origin,
        destination,
        ride.travelMode,
        waypoints,
      )).find((option) =>
        option.routeToken === candidate.routeToken &&
        option.encodedPolyline === candidate.encodedPolyline &&
        option.distanceM === candidate.distanceM &&
        option.durationS === candidate.durationS
      )
      : null);
  if (!verified) throw new RideApiError("route_candidate_required");

  const activeRoute = await deps.replaceActiveRoute({
    rideId,
    userId: auth.userId,
    expectedRouteVersion,
    ...(proof?.expectedStopIndex === undefined
      ? {}
      : { expectedStopIndex: proof.expectedStopIndex }),
    operationId,
    requestHash,
    origin,
    destination,
    travelMode: ride.travelMode,
    waypoints: withWaypointEtasS(waypoints, verified),
    candidate: verified,
  });
  return { activeRoute, replayed: false };
}

async function proposalRide(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  await requireMember(deps, rideId, auth.userId);
  return ride;
}
async function handleProposeRoute(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const ride = await proposalRide(deps, auth, body);
  if (ride.status !== "active") throw new RideApiError("ride_not_active");
  const proposalId = asOperationId(body.proposalId);
  const placeId = asNonEmptyString(body.placeId);
  const sessionToken = asNonEmptyString(body.sessionToken);
  const kind = body.kind;
  const version = body.expectedRouteVersion;
  if (
    !proposalId || !placeId || placeId.length > 256 || !sessionToken ||
    sessionToken.length > 100 ||
    (kind !== "destination" && kind !== "along_route_stop") ||
    !Number.isInteger(version) || (version as number) < 1
  ) {
    throw new RideApiError("invalid_proposal");
  }
  let stopPlan: RouteStopPlan | null = null;
  if (kind === "along_route_stop") {
    const rawPlan = body.stopPlan;
    if (rawPlan === undefined) {
      stopPlan = { category: "other", dwellS: 0, notes: "" };
    } else if (
      rawPlan && typeof rawPlan === "object" && !Array.isArray(rawPlan)
    ) {
      const plan = rawPlan as Record<string, unknown>;
      const allowedCategories = new Set<RouteStopPlan["category"]>([
        "fuel",
        "food",
        "rest",
        "meetup",
        "sightseeing",
        "other",
      ]);
      if (
        Object.keys(plan).sort().join(",") !== "category,dwellS,notes" ||
        typeof plan.category !== "string" ||
        !allowedCategories.has(plan.category as RouteStopPlan["category"]) ||
        !Number.isInteger(plan.dwellS) || (plan.dwellS as number) < 0 ||
        (plan.dwellS as number) > 7200 || typeof plan.notes !== "string" ||
        plan.notes.length > 160
      ) throw new RideApiError("invalid_proposal");
      stopPlan = {
        category: plan.category as RouteStopPlan["category"],
        dwellS: plan.dwellS as number,
        notes: plan.notes.trim(),
      };
    } else {
      throw new RideApiError("invalid_proposal");
    }
  } else if (body.stopPlan !== undefined) {
    throw new RideApiError("invalid_proposal");
  }
  const existing = await deps.getRouteProposal(ride.id, proposalId);
  if (existing) {
    const member = await requireMember(deps, ride.id, auth.userId);
    if (
      existing.proposerMemberId !== member.id ||
      existing.baseRouteVersion !== version || existing.kind !== kind ||
      existing.place.placeId !== placeId ||
      (kind === "along_route_stop" && (
        (existing.place.category ?? "other") !== stopPlan!.category ||
        (existing.place.dwellS ?? 0) !== stopPlan!.dwellS ||
        (existing.place.notes ?? "") !== stopPlan!.notes
      ))
    ) {
      throw new RideApiError("operation_id_conflict");
    }
    return { proposal: existing };
  }
  if (version !== ride.activeRouteVersion) {
    throw new RideApiError("route_version_mismatch");
  }
  await enforceRateLimit(deps, auth.userId, "route_proposal", ride.id);
  const place = await deps.getPlaceDetails(placeId, sessionToken);
  return {
    proposal: await deps.proposeRoute({
      rideId: ride.id,
      userId: auth.userId,
      proposalId,
      expectedRouteVersion: version as number,
      kind,
      place,
      stopPlan,
    }),
  };
}
async function proposalInputs(
  deps: RideApiDeps,
  ride: RideRecord,
  proposal: RouteProposalRecord,
  stopIndex: number,
) {
  if (proposal.status !== "pending") {
    throw new RideApiError("proposal_not_pending");
  }
  if (Date.parse(proposal.expiresAt) <= Date.parse(deps.currentTimeIso())) {
    throw new RideApiError("proposal_expired");
  }
  if (proposal.baseRouteVersion !== ride.activeRouteVersion) {
    throw new RideApiError("route_version_mismatch");
  }
  const base = await deps.getActiveRoute(ride.id, proposal.baseRouteVersion);
  if (!base) throw new RideApiError("route_required");
  const waypoints = (base.waypoints ?? []).slice(stopIndex);
  const destination = proposal.kind === "destination" ? proposal.place : {
    placeId: base.destinationPlaceId ?? "",
    name: base.destinationName,
    lat: base.destinationLat,
    lng: base.destinationLng,
  };
  if (proposal.kind === "along_route_stop") {
    if (
      waypoints.length >= 8 ||
      waypoints.some((stop) => stop.placeId === proposal.place.placeId)
    ) throw new RideApiError("invalid_waypoints");
    waypoints.push(proposal.place);
  }
  return { destination, waypoints, base };
}
async function handleProposalRoute(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
  approve: boolean,
) {
  const ride = await proposalRide(deps, auth, body);
  requireLeader(ride, auth.userId);
  if (ride.status !== "active") throw new RideApiError("ride_not_active");
  const proposalId = asOperationId(body.proposalId);
  if (!proposalId) throw new RideApiError("invalid_proposal");
  const proposal = await deps.getRouteProposal(ride.id, proposalId);
  if (!proposal) throw new RideApiError("proposal_not_found");
  const lat = body.originLat;
  const lng = body.originLng;
  if (
    typeof lat !== "number" || typeof lng !== "number" ||
    !validCoordinate(lat, -90, 90) || !validCoordinate(lng, -180, 180)
  ) throw new RideApiError("invalid_ride_details");
  const origin: PlaceDetails = {
    placeId: "",
    name: "Current location",
    lat,
    lng,
  };
  const candidate = approve ? asRouteCandidate(body.candidate) : null;
  const rawCandidate = approve && body.candidate &&
      typeof body.candidate === "object" && !Array.isArray(body.candidate)
    ? body.candidate as Record<string, unknown>
    : {};
  if (approve && !candidate) throw new RideApiError("route_candidate_required");
  const requestHash = approve
    ? await sha256Hex(
      JSON.stringify({
        proposalId,
        rideId: ride.id,
        originLat: lat,
        originLng: lng,
        candidate,
        ...(Object.hasOwn(rawCandidate, "candidateProof")
          ? {
            candidateProof: rawCandidate.candidateProof,
            ...(Object.hasOwn(rawCandidate, "legDurationsS")
              ? { candidateLegDurationsS: rawCandidate.legDurationsS }
              : {}),
          }
          : {}),
      }),
    )
    : "";
  if (approve && proposal.status === "approved") {
    return await deps.approveRouteProposal({
      rideId: ride.id,
      userId: auth.userId,
      proposalId,
      operationId: proposalId,
      expectedRouteVersion: proposal.baseRouteVersion,
      requestHash,
      origin,
      destination: proposal.place,
      travelMode: ride.travelMode,
      waypoints: [],
      candidate: candidate!,
    });
  }
  const hintedIndex = approve
    ? proofStopIndexHint(rawCandidate.candidateProof)
    : undefined;
  const snapshot = approve && hintedIndex !== undefined
    ? null
    : await deps.getRouteProgressSnapshot(ride.id);
  if (snapshot?.status === "waiting") throw new RideApiError("stop_waiting");
  const progress = snapshot?.routeVersion === proposal.baseRouteVersion
    ? snapshot
    : null;
  const stopIndex = hintedIndex ?? progress?.nextStopIndex ?? 0;
  if (!Number.isInteger(stopIndex) || stopIndex < 0 || stopIndex > 8) {
    throw new RideApiError("stop_progress_changed");
  }
  const { destination, waypoints, base } = await proposalInputs(
    deps,
    ride,
    proposal,
    stopIndex,
  );
  const stopSnapshotRequired = (base.waypoints?.length ?? 0) > 0 ||
    waypoints.length > 0;
  if (hintedIndex === undefined && !progress && stopSnapshotRequired) {
    throw new RideApiError("stop_progress_changed");
  }
  const context: ActiveCandidateContext = {
    userId: auth.userId,
    rideId: ride.id,
    proposalId,
    expectedRouteVersion: proposal.baseRouteVersion,
    origin,
    destination,
    travelMode: ride.travelMode,
    waypoints,
  };
  await enforceRateLimit(deps, auth.userId, "route_options", ride.id);
  if (!approve) {
    await validatedRouteProgress(
      deps,
      ride.id,
      proposal.baseRouteVersion,
      stopSnapshotRequired,
      progress?.nextStopIndex,
    );
    const key = await candidateProofKey(deps.routeCandidateProofSecret);
    const now = Date.parse(deps.currentTimeIso());
    if (stopSnapshotRequired && (!key || !Number.isFinite(now))) {
      throw new RideApiError("route_proof_unavailable");
    }
    const candidates = await deps.computeRouteCandidates(
      origin,
      destination,
      ride.travelMode,
      waypoints,
    );
    await validatedRouteProgress(
      deps,
      ride.id,
      proposal.baseRouteVersion,
      stopSnapshotRequired,
      progress?.nextStopIndex,
    );
    if (
      (await requireRide(deps, ride.id)).activeRouteVersion !==
        proposal.baseRouteVersion
    ) throw new RideApiError("route_version_mismatch");
    const signedCandidates = key && Number.isFinite(now)
      ? await Promise.all(candidates.map(async (option) => ({
        ...option,
        candidateProof: await issueCandidateProof(
          key,
          context,
          option,
          now,
          progress?.nextStopIndex,
        ),
      })))
      : candidates;
    return {
      proposal,
      origin,
      destination,
      waypoints,
      candidates: signedCandidates,
      baseRouteVersion: proposal.baseRouteVersion,
    };
  }
  const proof = Object.hasOwn(rawCandidate, "candidateProof")
    ? await verifyCandidateProof(
      deps.routeCandidateProofSecret,
      rawCandidate.candidateProof,
      context,
      candidate!,
      rawCandidate,
      Date.parse(deps.currentTimeIso()),
    )
    : null;
  if (stopSnapshotRequired && proof?.expectedStopIndex === undefined) {
    throw new RideApiError("stop_progress_changed");
  }
  if (proof?.expectedStopIndex !== undefined) {
    await validatedRouteProgress(
      deps,
      ride.id,
      proposal.baseRouteVersion,
      true,
      proof.expectedStopIndex,
    );
  }
  const verified = proof?.candidate ??
    (!Object.hasOwn(rawCandidate, "candidateProof")
      ? (await deps.computeRouteCandidates(
        origin,
        destination,
        ride.travelMode,
        waypoints,
      )).find((option) =>
        option.routeToken === candidate!.routeToken &&
        option.encodedPolyline === candidate!.encodedPolyline &&
        option.distanceM === candidate!.distanceM &&
        option.durationS === candidate!.durationS
      )
      : null);
  if (!verified) throw new RideApiError("route_candidate_required");
  return await deps.approveRouteProposal({
    rideId: ride.id,
    userId: auth.userId,
    proposalId,
    operationId: proposalId,
    expectedRouteVersion: proposal.baseRouteVersion,
    ...(proof?.expectedStopIndex === undefined
      ? {}
      : { expectedStopIndex: proof.expectedStopIndex }),
    requestHash,
    origin,
    destination,
    travelMode: ride.travelMode,
    waypoints,
    waypointEtasS: deriveWaypointEtasS(waypoints, verified),
    candidate: verified,
  });
}
async function handleResolveProposal(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const ride = await proposalRide(deps, auth, body);
  const proposalId = asOperationId(body.proposalId);
  const action = body.resolution;
  if (!proposalId || (action !== "reject" && action !== "cancel")) {
    throw new RideApiError("invalid_proposal_action");
  }
  if (action === "reject") requireLeader(ride, auth.userId);
  return {
    proposal: await deps.resolveRouteProposal(
      ride.id,
      auth.userId,
      proposalId,
      action,
    ),
  };
}

async function handleSelectRoute(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  await enforceRateLimit(deps, auth.userId, "select_route", rideId);
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);
  await requireMember(deps, rideId, auth.userId);
  const expectedRouteVersion = waitingRouteRevision(body, ride);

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

  const waypoints = parseRouteWaypoints(body.waypoints);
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
    waypoints,
  );
  const verifiedCandidate = candidates.find((option) =>
    option.encodedPolyline === candidate.encodedPolyline &&
    option.distanceM === candidate.distanceM
  );
  if (!verifiedCandidate) throw new RideApiError("route_candidate_required");

  const activeRoute = await deps.selectRoute({
    rideId: ride.id,
    routeToken: verifiedCandidate.routeToken,
    encodedPolyline: verifiedCandidate.encodedPolyline,
    distanceM: verifiedCandidate.distanceM,
    durationS: verifiedCandidate.durationS,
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
    waypoints: withWaypointEtasS(waypoints, verifiedCandidate),
    ...(expectedRouteVersion === undefined ? {} : { expectedRouteVersion }),
  });

  return { activeRoute };
}

async function handleSetTravelMode(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);
  if (ride.status !== "waiting") {
    throw new RideApiError("active_route_change_not_enabled");
  }
  if (body.travelMode !== "DRIVE" && body.travelMode !== "TWO_WHEELER") {
    throw new RideApiError("invalid_travel_mode");
  }
  const updated = await deps.setTravelMode(ride.id, body.travelMode);
  if (!updated) throw new RideApiError("active_route_change_not_enabled");
  return { ride: updated };
}

async function handleUpdateRideDetails(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");

  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);

  if (ride.status !== "waiting") {
    throw new RideApiError("active_route_change_not_enabled");
  }

  const originName = asNonEmptyString(body.originName);
  const destinationName = asNonEmptyString(body.destinationName);
  const originLat = Number(body.originLat);
  const originLng = Number(body.originLng);
  const destinationLat = Number(body.destinationLat);
  const destinationLng = Number(body.destinationLng);

  if (
    !originName ||
    !destinationName ||
    !validCoordinate(originLat, -90, 90) ||
    !validCoordinate(originLng, -180, 180) ||
    !validCoordinate(destinationLat, -90, 90) ||
    !validCoordinate(destinationLng, -180, 180)
  ) {
    throw new RideApiError("invalid_ride_details");
  }

  const updated = await deps.updateRideDetails({
    rideId: ride.id,
    originPlaceId: asNonEmptyString(body.originPlaceId),
    originName,
    originLat,
    originLng,
    destinationPlaceId: asNonEmptyString(body.destinationPlaceId),
    destinationName,
    destinationLat,
    destinationLng,
  });

  if (!updated) {
    throw new RideApiError("active_route_change_not_enabled");
  }

  return { ride: updated };
}

async function handleStart(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  const operationId = body.operationId == null
    ? null
    : asOperationId(body.operationId);
  if (body.operationId != null && !operationId) {
    throw new RideApiError("invalid_operation_id");
  }
  if (operationId) {
    const requestHash = await sha256Hex(
      JSON.stringify({ operationType: "start", rideId }),
    );
    return {
      ride: await deps.startWithOperation({
        operationId,
        requestHash,
        userId: auth.userId,
        rideId,
      }),
    };
  }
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
  const ended = await deps.endRide(ride.id, auth.userId);
  try {
    await deps.processPendingIdentityCleanup(ended.cleanupUserIds);
  } catch (error) {
    logSecurityEvent("identity_cleanup_failed", {
      actorUserId: auth.userId,
      scopeId: ride.id,
      errorClass: safeErrorClass(error),
    });
  }
  return { ride: ended.ride };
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

async function handleDeleteAccount(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  if (typeof body.endLedRides !== "boolean") {
    throw new RideApiError("invalid_end_led_rides");
  }
  const prepared = await deps.deleteAccount(auth.userId, body.endLedRides);
  try {
    const deletion = await deps.processPendingIdentityCleanup(
      prepared.cleanupUserIds,
    );
    return { deletion };
  } catch (error) {
    logSecurityEvent("identity_cleanup_failed", {
      actorUserId: auth.userId,
      errorClass: safeErrorClass(error),
    });
    return { deletion: "pending" };
  }
}

async function handleLocation(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  await enforceRateLimit(deps, auth.userId, "location", rideId);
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

async function requireActiveRideAndMember(
  deps: RideApiDeps,
  auth: AuthContext,
  rideId: string,
): Promise<{ ride: RideRecord; member: RideMemberRecord }> {
  const ride = await deps.getRideById(rideId);
  if (!ride) throw new RideApiError("ride_not_found");
  const member = await requireMember(deps, rideId, auth.userId);
  if (ride.status !== "active") throw new RideApiError("ride_not_active");
  return { ride, member };
}

async function handleCreateEvent(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  const eventId = asNonEmptyString(body.eventId);
  if (!rideId || !eventId || !eventIdPattern.test(eventId)) {
    throw new RideApiError("invalid_event_id");
  }
  const requestedType = body.type;
  const type = requestedType === "sos"
    ? "sos"
    : requestedType === "groupMessage"
    ? "talk"
    : null;
  if (!type) throw new RideApiError("invalid_event_type");
  if (type === "talk") {
    await enforceRateLimit(deps, auth.userId, "chat_message", rideId);
  }
  const { member } = await requireActiveRideAndMember(deps, auth, rideId);

  const existing = await deps.getEvent(rideId, eventId);
  if (existing) {
    if (existing.memberId !== member.id || existing.type !== type) {
      throw new RideApiError("event_id_conflict");
    }
    return { event: existing };
  }

  const parsedPayload = parseEventPayload(type, body.payload);
  const payload = type === "talk"
    ? { ...parsedPayload, senderName: member.displayName }
    : parsedPayload;
  const latitude = body.latitude == null ? null : Number(body.latitude);
  const longitude = body.longitude == null ? null : Number(body.longitude);
  const accuracyM = body.accuracyM == null ? null : Number(body.accuracyM);
  if (
    (latitude == null) !== (longitude == null) ||
    (latitude != null && !validCoordinate(latitude, -90, 90)) ||
    (longitude != null && !validCoordinate(longitude, -180, 180)) ||
    (accuracyM != null && (!Number.isFinite(accuracyM) || accuracyM < 0))
  ) {
    throw new RideApiError("invalid_event_location");
  }

  if (type === "sos") {
    const events = await deps.listEvents(rideId);
    const duplicate = events.find((event) =>
      event.memberId === member.id && event.type === "sos" &&
      event.status !== "resolved"
    );
    if (duplicate) return { event: duplicate };
  } else {
    const newestMessage = (await deps.listEvents(rideId)).find((event) =>
      event.memberId === member.id && event.type === "talk"
    );
    if (
      newestMessage &&
      Date.now() - Date.parse(newestMessage.createdAt) < 2_000
    ) {
      throw new RideApiError("event_rate_limited");
    }
  }

  return {
    event: await deps.createEvent({
      id: eventId,
      rideId,
      memberId: member.id,
      type,
      payload,
      latitude,
      longitude,
      accuracyM,
      routeProgressM: body.routeProgressM == null
        ? null
        : Number(body.routeProgressM),
      routeVersion: body.routeVersion == null
        ? null
        : Number(body.routeVersion),
    }),
  };
}

async function handleAcknowledgeEvent(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  const eventId = asNonEmptyString(body.eventId);
  if (!rideId || !eventId) throw new RideApiError("event_not_found");
  await enforceRateLimit(deps, auth.userId, "acknowledge_event", rideId);
  const { member } = await requireActiveRideAndMember(deps, auth, rideId);
  const event = await deps.getEvent(rideId, eventId);
  if (!event || event.type !== "sos") {
    throw new RideApiError("event_not_found");
  }
  if (event.memberId === member.id) {
    throw new RideApiError("cannot_acknowledge_own_sos");
  }
  if (event.status === "resolved") return { event };
  const acknowledgedAt = asNonEmptyString(body.acknowledgedAt);
  const acknowledgedAtMs = Date.parse(acknowledgedAt ?? "");
  if (
    acknowledgedAt == null ||
    !Number.isFinite(acknowledgedAtMs) ||
    acknowledgedAtMs > Date.now() + 30_000
  ) {
    throw new RideApiError("invalid_acknowledged_at");
  }
  return {
    event,
    acknowledgement: await deps.upsertEventAcknowledgement(
      eventId,
      member.id,
      acknowledgedAt,
    ),
  };
}

async function handleResolveEvent(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  const eventId = asNonEmptyString(body.eventId);
  if (!rideId || !eventId) throw new RideApiError("event_not_found");
  await enforceRateLimit(deps, auth.userId, "resolve_event", rideId);
  const { ride, member } = await requireActiveRideAndMember(
    deps,
    auth,
    rideId,
  );
  const event = await deps.getEvent(rideId, eventId);
  if (!event || event.type !== "sos") {
    throw new RideApiError("event_not_found");
  }
  if (event.memberId !== member.id && ride.leaderUserId !== auth.userId) {
    throw new RideApiError("event_resolve_forbidden");
  }
  if (event.status === "resolved") return { event };
  return { event: await deps.resolveEvent(eventId, member.id) };
}

async function handleSosRouteSummary(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  const eventId = asNonEmptyString(body.eventId);
  if (!rideId || !eventId) throw new RideApiError("event_not_found");

  const { ride, member } = await requireActiveRideAndMember(deps, auth, rideId);

  const receiverLatitude = body.receiverLatitude;
  const receiverLongitude = body.receiverLongitude;
  const receiverRecordedAt = asNonEmptyString(body.receiverRecordedAt);
  if (
    typeof receiverLatitude !== "number" ||
    typeof receiverLongitude !== "number" ||
    !validCoordinate(receiverLatitude, -90, 90) ||
    !validCoordinate(receiverLongitude, -180, 180) ||
    receiverRecordedAt == null ||
    !Number.isFinite(Date.parse(receiverRecordedAt))
  ) {
    throw new RideApiError("invalid_receiver_location");
  }

  const event = await deps.getEvent(rideId, eventId);
  if (!event || event.type !== "sos") {
    throw new RideApiError("event_not_found");
  }
  if (event.status === "resolved") {
    throw new RideApiError("sos_not_active");
  }

  // Cache is per (event, responder) since each responder has a different live
  // position; short TTL absorbs rapid client polling without ever hard-blocking
  // a genuine emergency request.
  const cached = await deps.getCachedSosRouteSummary(eventId, member.id, 15);
  if (cached) return { routeSummary: cached };

  const locations = await deps.listLatestLocations(rideId);
  const liveLocation = locations
    .filter((location) => location.memberId === event.memberId)
    .sort((a, b) => b.recordedAt.localeCompare(a.recordedAt))[0];
  const liveIsNewer = liveLocation != null &&
    Date.parse(liveLocation.recordedAt) > Date.parse(event.createdAt);
  const liveIsValid = liveLocation != null &&
    validCoordinate(liveLocation.latitude, -90, 90) &&
    validCoordinate(liveLocation.longitude, -180, 180);

  let destination: LatLng | null = null;
  let sosLocationRecordedAt = event.createdAt;
  if (liveIsNewer && liveIsValid) {
    destination = {
      lat: liveLocation.latitude,
      lng: liveLocation.longitude,
    };
    sosLocationRecordedAt = liveLocation.recordedAt;
  } else if (
    event.latitude != null && event.longitude != null &&
    validCoordinate(event.latitude, -90, 90) &&
    validCoordinate(event.longitude, -180, 180)
  ) {
    destination = { lat: event.latitude, lng: event.longitude };
  }
  if (!destination) {
    throw new RideApiError("sos_location_unavailable");
  }

  let route: FastestRouteSummary;
  try {
    route = await deps.computeFastestRouteSummary(
      { lat: receiverLatitude, lng: receiverLongitude },
      destination,
      ride.travelMode,
    );
  } catch {
    // Navigation is optional for SOS handling. A missing Google route must not
    // turn the emergency workflow into an HTTP error.
    return { routeSummary: null };
  }
  const routeSummary: SosRouteSummary = {
    eventId,
    ...route,
    sosLocationRecordedAt,
    receiverLocationRecordedAt: receiverRecordedAt,
    calculatedAt: deps.currentTimeIso(),
  };
  await deps.cacheSosRouteSummary(eventId, member.id, routeSummary);
  return { routeSummary };
}

async function handlePlaceSearch(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  await enforceRateLimit(deps, auth.userId, "place_search");
  const input = asNonEmptyString(body.input);
  const sessionToken = asNonEmptyString(body.sessionToken);
  if (!input || !sessionToken) return { suggestions: [] };
  const hasLatitude = Object.hasOwn(body, "latitude");
  const hasLongitude = Object.hasOwn(body, "longitude");
  let bias: PlaceSearchBias | undefined;
  if (hasLatitude || hasLongitude) {
    const latitude = body.latitude;
    const longitude = body.longitude;
    if (
      !hasLatitude || !hasLongitude ||
      typeof latitude !== "number" ||
      typeof longitude !== "number" ||
      !validCoordinate(latitude, -90, 90) ||
      !validCoordinate(longitude, -180, 180)
    ) {
      throw new RideApiError("invalid_location_bias");
    }
    bias = { latitude, longitude };
  }
  const suggestions = await deps.searchPlaces(input, sessionToken, bias);
  return { suggestions };
}

async function handleAlongRouteSearch(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError("ride_not_found");
  await enforceRateLimit(deps, auth.userId, "along_route_search", rideId);
  const ride = await requireRide(deps, rideId);
  await requireMember(deps, rideId, auth.userId);
  if (ride.status !== "active") throw new RideApiError("ride_not_active");
  if (ride.activeRouteVersion == null) throw new RideApiError("route_required");
  if (body.expectedRouteVersion !== ride.activeRouteVersion) {
    throw new RideApiError("route_version_mismatch");
  }
  const input = asNonEmptyString(body.input);
  const { originLat, originLng } = body;
  if (
    !input || input.length > 100 ||
    typeof originLat !== "number" || typeof originLng !== "number" ||
    !validCoordinate(originLat, -90, 90) ||
    !validCoordinate(originLng, -180, 180)
  ) {
    throw new RideApiError("invalid_ride_details");
  }
  const route = await deps.getActiveRoute(rideId, ride.activeRouteVersion);
  if (!route?.encodedPolyline) throw new RideApiError("route_required");
  const places = await deps.searchPlacesAlongRoute(
    input,
    route.encodedPolyline,
    { lat: originLat, lng: originLng },
  );
  const latest = await requireRide(deps, rideId);
  if (
    latest.activeRouteVersion !== route.version || latest.status !== "active"
  ) {
    throw new RideApiError("route_version_mismatch");
  }
  return { baseRouteVersion: route.version, places: places.slice(0, 5) };
}

async function handlePlaceDetails(
  deps: RideApiDeps,
  auth: AuthContext,
  body: Record<string, unknown>,
) {
  await enforceRateLimit(deps, auth.userId, "place_details");
  const placeId = asNonEmptyString(body.placeId);
  const sessionToken = asNonEmptyString(body.sessionToken);
  if (!placeId || !sessionToken) throw new RideApiError("place_required");
  const place = await deps.getPlaceDetails(placeId, sessionToken);
  return { place };
}

/** Fail-closed: any missing/invalid/expired expiry on a non-free plan reports
 * `free` rather than risk granting unlimited access from bad data. `NULL`
 * never means "forever" — a future non-expiring entitlement must model that
 * explicitly instead. */
export function computeEffectivePlan(
  entitlement: EntitlementRecord,
  now: Date,
): EntitlementRecord["plan"] {
  if (entitlement.plan === "free") return "free";
  if (!entitlement.entitlementValidUntil) return "free";
  const expiry = new Date(entitlement.entitlementValidUntil).getTime();
  if (!Number.isFinite(expiry) || now.getTime() >= expiry) return "free";
  return entitlement.plan;
}

async function handleEntitlementState(deps: RideApiDeps, auth: AuthContext) {
  await enforceRateLimit(deps, auth.userId, "entitlement_state");
  const entitlement = await deps.getOrCreateEntitlement(auth.userId);
  const now = new Date();
  return {
    effectivePlan: computeEffectivePlan(entitlement, now),
    trialConsumed: entitlement.trialConsumed,
    trialExpiresAt: entitlement.trialExpiresAt,
    entitlementValidUntil: entitlement.entitlementValidUntil,
    serverTime: now.toISOString(),
  };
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
      case "create_operation_state":
        return await handleCreateOperationState(deps, auth, body);
      case "operation_state":
        return await handleOperationState(deps, auth, body);
      case "preview":
        return await handlePreview(deps, auth, body);
      case "join":
        return await handleJoin(deps, auth, body);
      case "state":
        return await handleState(deps, auth, body);
      case "route_progress":
        return await handleUpdateRouteProgress(deps, auth, body);
      case "route_options":
        return await handleRouteOptions(deps, auth, body);
      case "active_route_options":
        return await handleActiveRouteOptions(deps, auth, body);
      case "replace_active_route":
        return await handleReplaceActiveRoute(deps, auth, body);
      case "route_preview":
        return await handleRoutePreview(deps, auth, body);
      case "set_travel_mode":
        return await handleSetTravelMode(deps, auth, body);
      case "update_ride_details":
        return await handleUpdateRideDetails(deps, auth, body);
      case "select_route":
        return await handleSelectRoute(deps, auth, body);
      case "propose_route":
        return await handleProposeRoute(deps, auth, body);
      case "preview_route_proposal":
        return await handleProposalRoute(deps, auth, body, false);
      case "approve_route_proposal":
        return await handleProposalRoute(deps, auth, body, true);
      case "resolve_route_proposal":
        return await handleResolveProposal(deps, auth, body);
      case "list_route_proposals": {
        const ride = await proposalRide(deps, auth, body);
        await enforceRateLimit(deps, auth.userId, "state", ride.id);
        return {
          proposals: await deps.listRouteProposals(ride.id, auth.userId),
        };
      }
      case "start":
        return await handleStart(deps, auth, body);
      case "end":
        return await handleEnd(deps, auth, body);
      case "leave":
        return await handleLeave(deps, auth, body);
      case "delete_account":
        return await handleDeleteAccount(deps, auth, body);
      case "location":
        return await handleLocation(deps, auth, body);
      case "set_avatar":
        return await handleSetAvatar(deps, auth, body);
      case "create_event":
        return await handleCreateEvent(deps, auth, body);
      case "acknowledge_event":
        return await handleAcknowledgeEvent(deps, auth, body);
      case "resolve_event":
        return await handleResolveEvent(deps, auth, body);
      case "sos_route_summary":
        return await handleSosRouteSummary(deps, auth, body);
      case "place_search":
        return await handlePlaceSearch(deps, auth, body);
      case "along_route_search":
        return await handleAlongRouteSearch(deps, auth, body);
      case "place_details":
        return await handlePlaceDetails(deps, auth, body);
      case "entitlement_state":
        return await handleEntitlementState(deps, auth);
      default:
        return { error: "unknown_action" };
    }
  } catch (error) {
    const knownCodes = new Set([
      "invalid_proposal",
      "invalid_proposal_action",
      "proposal_not_found",
      "proposal_not_pending",
      "proposal_expired",
      "proposal_owner_only",
      "proposal_payload_mismatch",
      "invalid_waypoints",
      "ride_not_found",
      "leader_only",
      "not_a_member",
      "leader_must_end",
      "leader_must_end_before_account_delete",
      "invalid_end_led_rides",
      "route_required",
      "active_route_change_not_enabled",
      "ride_not_active",
      "route_version_mismatch",
      "route_candidate_required",
      "route_proof_unavailable",
      "operation_id_conflict",
      "group_not_ready",
      "stop_waiting",
      "stop_progress_changed",
      "stop_not_waiting",
      "stop_dwell_not_complete",
      "invalid_route_progress",
      "invalid_route_progress_action",
      "invalid_stop_index",
      "stop_index_mismatch",
      "invalid_operation_id",
      "place_required",
      "invalid_travel_mode",
    ]);
    const authorizationCodes = new Set([
      "leader_only",
      "not_a_member",
      "leader_must_end",
      "leader_must_end_before_account_delete",
      "event_resolve_forbidden",
      "cannot_acknowledge_own_sos",
    ]);
    const errorCode = error && typeof error === "object" && "message" in error
      ? String(error.message)
      : null;
    if (errorCode && authorizationCodes.has(errorCode)) {
      logSecurityEvent("authorization_failed", {
        action: typeof body.action === "string" ? body.action : undefined,
        code: errorCode,
        actorUserId: auth.userId,
        scopeId: typeof body.rideId === "string" ? body.rideId : undefined,
      });
    }
    if (
      error && typeof error === "object" && "message" in error &&
      knownCodes.has(String(error.message))
    ) {
      return { error: String(error.message) };
    }
    if (error instanceof RideApiError) {
      return error.retryAfterSeconds !== undefined
        ? { error: error.code, retryAfterSeconds: error.retryAfterSeconds }
        : { error: error.code };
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

export function createSupabaseRideApiDeps(
  // deno-lint-ignore no-explicit-any -- Supabase's generated client surface is injected here.
  supabase: any,
  googleApiKey: string,
  routeCandidateProofSecret?: string,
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

  const mapProposal = (row: Record<string, unknown>): RouteProposalRecord => ({
    proposalId: row.id as string,
    rideId: row.ride_id as string,
    proposerMemberId: row.proposer_member_id as string,
    proposerName: row.proposer_name as string,
    baseRouteVersion: row.base_route_version as number,
    kind: row.kind as RouteProposalRecord["kind"],
    place: row.place as PlaceDetails,
    status: row.status as RouteProposalRecord["status"],
    createdAt: row.created_at as string,
    expiresAt: row.expires_at as string,
    resolvedAt: row.resolved_at as string | null,
    resolutionReason: row.resolution_reason as string | null,
    appliedRouteVersion: row.applied_route_version as number | null,
  });

  const mapMember = (row: Record<string, unknown>): RideMemberRecord => ({
    id: row.id as string,
    rideId: row.ride_id as string,
    userId: row.user_id as string,
    displayName: row.display_name as string,
    role: row.role as MemberRole,
    joinedAt: row.joined_at as string,
    avatarPath: (row.avatar_path as string | null) ?? null,
    leftAt: (row.left_at as string | null) ?? null,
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
    waypoints: parseRouteWaypoints(row.waypoints),
  });

  const mapRouteProgress = (
    value: Record<string, unknown>,
  ): RideRouteProgressRecord => ({
    routeVersion: value.routeVersion as number,
    nextStopIndex: value.nextStopIndex as number,
    status: value.status as RouteProgressStatus,
    arrivedMemberIds: (value.arrivedMemberIds as string[] | null) ?? [],
    ...(typeof value.minimumDepartureAt === "string"
      ? { minimumDepartureAt: value.minimumDepartureAt }
      : {}),
    ...(typeof value.waitingSince === "string"
      ? { waitingSince: value.waitingSince }
      : {}),
    ...(Array.isArray(value.stopStates)
      ? {
        stopStates: value.stopStates as NonNullable<
          RideRouteProgressRecord["stopStates"]
        >,
      }
      : {}),
  });

  const mapEvent = (row: Record<string, unknown>): RideEventRecord => ({
    id: row.id as string,
    rideId: row.ride_id as string,
    memberId: row.member_id as string,
    type: row.type as string,
    status: row.status as string,
    payload: (row.payload as Record<string, unknown> | null) ?? {},
    latitude: (row.latitude as number | null) ?? null,
    longitude: (row.longitude as number | null) ?? null,
    accuracyM: (row.accuracy_m as number | null) ?? null,
    routeProgressM: (row.route_progress_m as number | null) ?? null,
    routeVersion: (row.route_version as number | null) ?? null,
    createdAt: row.created_at as string,
    updatedAt: (row.updated_at as string | null) ?? row.created_at as string,
    acknowledgedAt: (row.acknowledged_at as string | null) ?? null,
    acknowledgedByMemberId: (row.acknowledged_by_member_id as string | null) ??
      null,
    resolvedAt: (row.resolved_at as string | null) ?? null,
    resolvedByMemberId: (row.resolved_by_member_id as string | null) ?? null,
  });

  const mapEventAcknowledgement = (
    row: Record<string, unknown>,
  ): RideEventAcknowledgementRecord => ({
    eventId: row.event_id as string,
    memberId: row.member_id as string,
    acknowledgedAt: row.acknowledged_at as string,
  });

  return {
    routeCandidateProofSecret,
    async createRide(input) {
      for (let attempt = 0; attempt < 5; attempt++) {
        const { data, error } = await supabase.rpc("ride_api_v2_create", {
          p_user_id: input.leaderUserId,
          p_code: generateRideCode(),
          p_operation_id: input.operationId,
          p_request_hash: input.requestHash,
          p_input: input,
        });
        if (!error) {
          if (!data.ride || !data.member) {
            throw new RideApiError("operation_result_unavailable");
          }
          return {
            ride: mapRide(data.ride),
            member: mapMember(data.member),
            activeRoute: data.activeRoute ? mapRoute(data.activeRoute) : null,
          };
        }
        if (String(error.message).includes("operation_id_conflict")) {
          throw new RideApiError("operation_id_conflict");
        }
        if (String(error.message).includes("operation_in_progress")) {
          throw new RideApiError("operation_in_progress");
        }
        if (error.code !== "23505") throw error;
      }
      throw new RideApiError("code_generation_failed");
    },

    async getCreateOperation(userId, operationId) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_get_create_operation",
        { p_user_id: userId, p_operation_id: operationId },
      );
      if (error) throw error;
      if (!data) return null;
      return {
        operationId: data.operationId as string,
        status: data.status as CreateOperationRecord["status"],
        rideId: (data.rideId as string | null) ?? null,
        memberId: (data.memberId as string | null) ?? null,
        ride: data.ride ? mapRide(data.ride) : null,
        member: data.member ? mapMember(data.member) : null,
        activeRoute: data.activeRoute ? mapRoute(data.activeRoute) : null,
      };
    },

    async getClientOperation(userId, operationId, operationType) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_get_client_operation",
        {
          p_user_id: userId,
          p_operation_id: operationId,
          p_operation_type: operationType,
        },
      );
      if (error) throw error;
      if (!data) return null;
      return {
        operationId: data.operationId as string,
        operationType: data.operationType as ClientOperationType,
        requestHash: data.requestHash as string,
        status: data.status as ClientOperationRecord["status"],
        rideId: (data.rideId as string | null) ?? null,
        memberId: (data.memberId as string | null) ?? null,
        errorCode: (data.errorCode as string | null) ?? null,
        ride: data.ride ? mapRide(data.ride) : null,
        member: data.member ? mapMember(data.member) : null,
        activeRoute: data.activeRoute ? mapRoute(data.activeRoute) : null,
      };
    },

    async joinWithOperation(input) {
      const { data, error } = await supabase.rpc("ride_api_v2_join_operation", {
        p_user_id: input.userId,
        p_operation_id: input.operationId,
        p_request_hash: input.requestHash,
        p_code: input.code,
        p_display_name: input.displayName,
      });
      if (error) {
        const code = String(error.message);
        if (code.includes("operation_id_conflict")) {
          throw new RideApiError("operation_id_conflict");
        }
        if (code.includes("operation_in_progress")) {
          throw new RideApiError("operation_in_progress");
        }
        throw error;
      }
      if (!data?.ride || !data?.member) {
        throw new RideApiError("operation_result_unavailable");
      }
      return { ride: mapRide(data.ride), member: mapMember(data.member) };
    },

    async startWithOperation(input) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_start_ride_operation",
        {
          p_user_id: input.userId,
          p_operation_id: input.operationId,
          p_request_hash: input.requestHash,
          p_ride_id: input.rideId,
        },
      );
      if (error) {
        const code = String(error.message);
        if (code.includes("operation_id_conflict")) {
          throw new RideApiError("operation_id_conflict");
        }
        if (code.includes("operation_in_progress")) {
          throw new RideApiError("operation_in_progress");
        }
        throw error;
      }
      if (!data?.ride) throw new RideApiError("operation_result_unavailable");
      return mapRide(data.ride);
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
      const { data, error } = await supabase.from("ride_events").select()
        .eq("ride_id", rideId).order("created_at", { ascending: false });
      if (error) throw error;
      return (data ?? []).map(mapEvent);
    },

    async listEventAcknowledgements(rideId) {
      const { data, error } = await supabase.from(
        "ride_event_acknowledgements",
      ).select("event_id,member_id,acknowledged_at,ride_events!inner(ride_id)")
        .eq("ride_events.ride_id", rideId);
      if (error) throw error;
      return (data ?? []).map(mapEventAcknowledgement);
    },

    async getEvent(rideId, eventId) {
      const { data, error } = await supabase.from("ride_events").select()
        .eq("ride_id", rideId).eq("id", eventId).maybeSingle();
      if (error) throw error;
      return data ? mapEvent(data) : null;
    },

    async createEvent(input) {
      const { data, error } = await supabase.from("ride_events").insert({
        id: input.id,
        ride_id: input.rideId,
        member_id: input.memberId,
        type: input.type,
        severity: input.type === "sos" ? "emergency" : "info",
        message: typeof input.payload.text === "string"
          ? input.payload.text
          : null,
        status: "open",
        payload: input.payload,
        latitude: input.latitude,
        longitude: input.longitude,
        accuracy_m: input.accuracyM,
        route_progress_m: input.routeProgressM,
        route_version: input.routeVersion,
      }).select().single();
      if (error?.code === "23505" && input.type === "sos") {
        const { data: existing, error: existingError } = await supabase
          .from("ride_events").select().eq("ride_id", input.rideId)
          .eq("member_id", input.memberId).eq("type", "sos")
          .neq("status", "resolved").maybeSingle();
        if (existingError) throw existingError;
        if (existing) return mapEvent(existing);
      }
      if (error) throw error;
      return mapEvent(data);
    },

    async upsertEventAcknowledgement(eventId, memberId, acknowledgedAt) {
      const { error } = await supabase.from("ride_event_acknowledgements")
        .upsert({
          event_id: eventId,
          member_id: memberId,
          acknowledged_at: acknowledgedAt,
        }, {
          onConflict: "event_id,member_id",
          ignoreDuplicates: true,
        });
      if (error) throw error;
      const { data, error: selectError } = await supabase.from(
        "ride_event_acknowledgements",
      ).select("event_id,member_id,acknowledged_at").eq("event_id", eventId)
        .eq("member_id", memberId).single();
      if (selectError) throw selectError;
      return mapEventAcknowledgement(data);
    },

    async resolveEvent(eventId, memberId) {
      const now = new Date().toISOString();
      const { data, error } = await supabase.from("ride_events").update({
        status: "resolved",
        resolved_at: now,
        resolved_by_member_id: memberId,
        updated_at: now,
      }).eq("id", eventId).neq("status", "resolved").select().single();
      if (error) throw error;
      return mapEvent(data);
    },

    async getActiveRoute(rideId, version) {
      if (version === undefined) {
        version = (await this.getRideById(rideId))?.activeRouteVersion ?? null;
      }
      if (version == null) return null;
      const { data, error } = await supabase
        .from("ride_routes")
        .select()
        .eq("ride_id", rideId)
        .eq("version", version)
        .maybeSingle();
      if (error) throw error;
      return data ? mapRoute(data) : null;
    },

    async getRouteProgress(rideId, routeVersion) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_get_route_progress",
        { p_ride_id: rideId, p_route_version: routeVersion },
      );
      if (error) throw error;
      if (!data) return null;
      return mapRouteProgress(data as Record<string, unknown>);
    },

    async getRouteProgressSnapshot(rideId) {
      const { data, error } = await supabase.from("ride_route_progress")
        .select("route_version,next_stop_index,status")
        .eq("ride_id", rideId).maybeSingle();
      if (error) throw new RideApiError("server_error");
      return data
        ? mapRouteProgress({
          routeVersion: data.route_version,
          nextStopIndex: data.next_stop_index,
          status: data.status,
        })
        : null;
    },

    async updateRouteProgress(input) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_update_route_progress",
        {
          p_ride_id: input.rideId,
          p_user_id: input.userId,
          p_route_version: input.routeVersion,
          p_stop_index: input.stopIndex,
          p_action: input.action,
          p_operation_id: input.operationId,
          p_request_hash: input.requestHash,
        },
      );
      if (error) {
        const code = String(error.message);
        if (
          [
            "ride_not_found",
            "not_a_member",
            "leader_only",
            "ride_not_active",
            "route_version_mismatch",
            "invalid_stop_index",
            "stop_index_mismatch",
            "stop_not_waiting",
            "group_not_ready",
            "operation_id_conflict",
          ].some((expected) => code.includes(expected))
        ) {
          throw new RideApiError(code);
        }
        throw error;
      }
      if (!data || typeof data !== "object") {
        throw new RideApiError("route_progress_unavailable");
      }
      return mapRouteProgress(data as Record<string, unknown>);
    },

    async getActiveRouteReplacement(rideId, operationId) {
      const { data, error } = await supabase.from("ride_routes").select()
        .eq("ride_id", rideId)
        .eq("replacement_operation_id", operationId)
        .maybeSingle();
      if (error) throw error;
      if (!data) return null;
      return {
        route: mapRoute(data),
        createdBy: data.created_by as string,
        requestHash: data.replacement_request_hash as string,
      };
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
          p_waypoints: input.waypoints ?? [],
          ...(input.expectedRouteVersion === undefined
            ? {}
            : { p_expected_route_version: input.expectedRouteVersion }),
        })
        .single();
      if (error) throw error;
      return mapRoute(data);
    },

    async replaceActiveRoute(input) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_replace_active_route",
        {
          p_ride_id: input.rideId,
          p_user_id: input.userId,
          p_expected_version: input.expectedRouteVersion,
          p_operation_id: input.operationId,
          p_request_hash: input.requestHash,
          p_route: {
            routeToken: input.candidate.routeToken,
            encodedPolyline: input.candidate.encodedPolyline,
            distanceM: input.candidate.distanceM,
            durationS: input.candidate.durationS,
            originLat: input.origin.lat,
            originLng: input.origin.lng,
            destinationPlaceId: input.destination.placeId,
            destinationName: input.destination.name,
            destinationLat: input.destination.lat,
            destinationLng: input.destination.lng,
            waypoints: parseRouteWaypoints(input.waypoints),
            ...(input.expectedStopIndex === undefined
              ? {}
              : { expectedStopIndex: input.expectedStopIndex }),
          },
        },
      ).single();
      if (error) {
        const code = String(error.message);
        const publicError = [
          "stop_waiting",
          "stop_progress_changed",
          "route_version_mismatch",
          "leader_only",
          "not_a_member",
          "ride_not_active",
          "operation_id_conflict",
        ].find(
          (expected) => code.includes(expected),
        );
        if (publicError) throw new RideApiError(publicError);
        throw error;
      }
      if (!data) throw new RideApiError("operation_result_unavailable");
      return mapRoute(data);
    },

    async proposeRoute(input) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_propose_route_with_stop_plan",
        {
          p_ride_id: input.rideId,
          p_user_id: input.userId,
          p_proposal_id: input.proposalId,
          p_expected_version: input.expectedRouteVersion,
          p_kind: input.kind,
          p_place: input.place,
          p_stop_plan: input.stopPlan ?? null,
        },
      );
      if (error) throw error;
      return data as RouteProposalRecord;
    },
    async listRouteProposals(rideId, userId) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_list_route_proposals",
        { p_ride_id: rideId, p_user_id: userId },
      );
      if (error) throw error;
      return data as RouteProposalRecord[];
    },
    async getRouteProposal(rideId, proposalId) {
      const { data, error } = await supabase.from("ride_route_proposals")
        .select("*").eq("ride_id", rideId).eq("id", proposalId).maybeSingle();
      if (error) throw error;
      return data ? mapProposal(data) : null;
    },
    async resolveRouteProposal(rideId, userId, proposalId, action) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_resolve_route_proposal",
        {
          p_ride_id: rideId,
          p_user_id: userId,
          p_proposal_id: proposalId,
          p_action: action,
        },
      );
      if (error) throw error;
      return data as RouteProposalRecord;
    },
    async approveRouteProposal(input) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_approve_route_proposal_with_stop_etas",
        {
          p_ride_id: input.rideId,
          p_user_id: input.userId,
          p_proposal_id: input.proposalId,
          p_request_hash: input.requestHash,
          p_waypoint_etas_s: input.waypointEtasS ?? null,
          p_route: {
            routeToken: input.candidate.routeToken,
            encodedPolyline: input.candidate.encodedPolyline,
            distanceM: input.candidate.distanceM,
            durationS: input.candidate.durationS,
            originLat: input.origin.lat,
            originLng: input.origin.lng,
            destinationPlaceId: input.destination.placeId,
            destinationName: input.destination.name,
            destinationLat: input.destination.lat,
            destinationLng: input.destination.lng,
            waypoints: input.waypoints,
            ...(input.expectedStopIndex === undefined
              ? {}
              : { expectedStopIndex: input.expectedStopIndex }),
          },
        },
      );
      if (error) {
        const code = String(error.message);
        const stopError = ["stop_waiting", "stop_progress_changed"].find(
          (expected) => code.includes(expected),
        );
        if (stopError) throw new RideApiError(stopError);
        throw error;
      }
      if (data.error) throw new RideApiError(data.error);
      return {
        proposal: data.proposal as RouteProposalRecord,
        activeRoute: mapRoute(data.activeRoute),
      };
    },

    async setTravelMode(rideId, travelMode) {
      const { data, error } = await supabase.from("rides").update({
        travel_mode: travelMode,
        active_route_version: null,
      }).eq("id", rideId).eq("status", "waiting").select().maybeSingle();
      if (error) throw error;
      return data ? mapRide(data) : null;
    },

    async updateRideDetails(input) {
      const { data, error } = await supabase
        .from("rides")
        .update({
          origin_place_id: input.originPlaceId,
          origin_name: input.originName,
          origin_lat: input.originLat,
          origin_lng: input.originLng,
          destination_place_id: input.destinationPlaceId,
          destination_name: input.destinationName,
          destination_lat: input.destinationLat,
          destination_lng: input.destinationLng,
          active_route_version: null,
        })
        .eq("id", input.rideId)
        .eq("status", "waiting")
        .select()
        .maybeSingle();

      if (error) throw error;
      return data ? mapRide(data) : null;
    },

    async startRide(rideId, userId) {
      const { data, error } = await supabase
        .rpc("ride_api_v2_start_ride", { p_ride_id: rideId, p_user_id: userId })
        .single();
      if (error) throw error;
      return mapRide(data);
    },

    async endRide(rideId, userId) {
      const { data, error } = await supabase.rpc("ride_api_v2_end_ride", {
        p_ride_id: rideId,
        p_user_id: userId,
      });
      if (error) throw error;
      const payload = data as {
        ride?: Record<string, unknown>;
        cleanupUserIds?: unknown[];
      } | null;
      if (!payload?.ride || !Array.isArray(payload.cleanupUserIds)) {
        throw new Error("invalid_end_response");
      }
      return {
        ride: mapRide(payload.ride),
        cleanupUserIds: payload.cleanupUserIds.filter((
          value,
        ): value is string => typeof value === "string"),
      };
    },

    async leaveRide(rideId, userId) {
      const { error } = await supabase.rpc("ride_api_v2_leave_ride", {
        p_ride_id: rideId,
        p_user_id: userId,
      });
      if (error) throw error;
    },

    async deleteAccount(userId, endLedRides) {
      const { data, error } = await supabase.rpc(
        "ride_api_v2_prepare_account_deletion",
        {
          p_user_id: userId,
          p_end_led_rides: endLedRides,
        },
      );
      if (error) throw error;
      const payload = data as { cleanupUserIds?: unknown[] } | null;
      if (!payload || !Array.isArray(payload.cleanupUserIds)) {
        throw new Error("invalid_account_deletion_response");
      }
      return {
        cleanupUserIds: payload.cleanupUserIds.filter(
          (value): value is string => typeof value === "string",
        ),
      };
    },

    async processPendingIdentityCleanup(userIds) {
      const uniqueUserIds = [...new Set(userIds)];
      if (uniqueUserIds.length === 0) return "complete";

      const { data, error } = await supabase.rpc(
        "ride_api_v2_get_pending_identity_cleanup",
        { p_user_ids: uniqueUserIds },
      );
      if (error) throw error;
      const pending = ((data ?? []) as Array<Record<string, unknown>>).map(
        (row): PendingIdentityCleanup => ({
          userId: row.user_id as string,
          avatarPath: (row.avatar_path as string | null) ?? null,
          deleteLinkedAccount: row.delete_linked_account === true,
        }),
      );

      const cleanupDeps: IdentityCleanupDeps = {
        async getUser(cleanupUserId) {
          const { data: userData, error: userError } = await supabase.auth.admin
            .getUserById(cleanupUserId);
          if (userError) {
            const status = Number((userError as { status?: unknown }).status);
            const code = String((userError as { code?: unknown }).code ?? "");
            if (status === 404 || code === "user_not_found") return null;
            throw userError;
          }
          return userData?.user
            ? { isAnonymous: userData.user.is_anonymous === true }
            : null;
        },
        async hasActiveMembership(cleanupUserId) {
          const { data: active, error: activeError } = await supabase.rpc(
            "ride_api_v2_has_active_membership",
            { p_user_id: cleanupUserId },
          );
          if (activeError) throw activeError;
          return active === true;
        },
        async removeAvatar(path) {
          const { error: storageError } = await supabase.storage
            .from("ride-avatars").remove([path]);
          if (storageError) throw storageError;
        },
        async deleteAuthUser(cleanupUserId) {
          const { error: authError } = await supabase.auth.admin.deleteUser(
            cleanupUserId,
          );
          if (authError) throw authError;
        },
        async finish(cleanupUserId) {
          const { error: finishError } = await supabase.rpc(
            "ride_api_v2_finish_identity_cleanup",
            { p_user_id: cleanupUserId },
          );
          if (finishError) throw finishError;
        },
        async recordFailure(cleanupUserId, reason) {
          logSecurityEvent("identity_cleanup_failed", {
            actorUserId: cleanupUserId,
            errorClass: reason,
          });
          const { error: recordError } = await supabase.rpc(
            "ride_api_v2_record_identity_cleanup_failure",
            {
              p_user_id: cleanupUserId,
              p_error_class: reason,
            },
          );
          if (recordError) throw recordError;
        },
      };

      return await runPendingIdentityCleanup(cleanupDeps, pending);
    },

    searchPlaces: (input, sessionToken, bias) =>
      searchPlaces(input, sessionToken, bias, googleApiKey),
    searchPlacesAlongRoute: (input, encodedPolyline, origin) =>
      searchPlacesAlongRoute(input, encodedPolyline, origin, googleApiKey),
    getPlaceDetails: (placeId, sessionToken) =>
      getPlace(placeId, sessionToken, googleApiKey),
    computeRouteCandidates: (origin, destination, travelMode, waypoints = []) =>
      computeRouteCandidates(
        origin,
        destination,
        travelMode,
        googleApiKey,
        fetch,
        waypoints,
      ),
    computeFastestRouteSummary: (origin, destination, travelMode) =>
      computeFastestRouteSummary(
        origin,
        destination,
        travelMode,
        googleApiKey,
      ),
    currentTimeIso: () => new Date().toISOString(),

    async checkRateLimit(subject, action, scopeId, windowSeconds, maxCount) {
      const { data, error } = await supabase.rpc("rate_limit_check", {
        p_subject: subject,
        p_action: action,
        p_scope_id: scopeId ?? "-",
        p_window_seconds: windowSeconds,
        p_max_count: maxCount,
      }).single();
      if (error) throw error;
      return {
        allowed: data.allowed as boolean,
        retryAfterSeconds: data.retry_after_seconds as number,
      };
    },

    async getCachedSosRouteSummary(eventId, memberId, maxAgeSeconds) {
      const { data, error } = await supabase.rpc(
        "sos_route_summary_cache_get",
        {
          p_event_id: eventId,
          p_member_id: memberId,
          p_max_age_seconds: maxAgeSeconds,
        },
      );
      if (error) throw error;
      return (data as SosRouteSummary | null) ?? null;
    },

    async cacheSosRouteSummary(eventId, memberId, summary) {
      const { error } = await supabase.rpc("sos_route_summary_cache_put", {
        p_event_id: eventId,
        p_member_id: memberId,
        p_summary: summary,
      });
      if (error) throw error;
    },

    async getOrCreateEntitlement(userId) {
      const { data, error } = await supabase
        .rpc("entitlement_get_or_create", { p_user_id: userId })
        .single();
      if (error) throw error;
      return {
        userId: data.user_id as string,
        plan: data.plan as EntitlementRecord["plan"],
        trialStartedAt: (data.trial_started_at as string | null) ?? null,
        trialExpiresAt: (data.trial_expires_at as string | null) ?? null,
        trialConsumed: data.trial_consumed as boolean,
        entitlementSource: data.entitlement_source as string,
        entitlementValidUntil:
          (data.entitlement_valid_until as string | null) ?? null,
      };
    },
  };
}
