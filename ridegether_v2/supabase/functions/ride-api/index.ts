// RideGether ride-api Edge Function.
//
// RECONSTRUCTION NOTE: the real production `ride-api` function was not available in
// this workspace (only the design/plan docs were). The action handlers below are a
// fresh implementation of the contract described in
// docs/superpowers/specs/2026-09-13-ridegether-v2-design.md (Sections 13-14) plus the
// route-selection actions from the Stage 1 plan. Reconcile with the real deployed
// function before this ever replaces it in production.
//
// Design: `handleRideApiAction` and the `RideApiDeps` interface are pure/testable and
// take no Deno permissions (no env/network access) so `deno test` can exercise every
// action with an in-memory fake. Only the `Deno.serve` entrypoint at the bottom talks
// to real Supabase/Google services, and only runs when this module is executed
// directly (guarded by `import.meta.main`), never when imported by tests.

import {
  computeRouteCandidates,
  getPlace,
  searchPlaces,
  type PlaceDetails,
  type PlaceSuggestion,
  type RouteCandidate,
  type TravelMode,
} from './route_helpers.ts';

export type RideStatus = 'waiting' | 'active' | 'ended';
export type MemberRole = 'leader' | 'rider';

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
  recordedAt: string;
}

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
  createRide(input: CreateRideInput): Promise<{ ride: RideRecord; member: RideMemberRecord }>;
  getRideByCode(code: string): Promise<RideRecord | null>;
  getRideById(rideId: string): Promise<RideRecord | null>;
  getMember(rideId: string, userId: string): Promise<RideMemberRecord | null>;
  addMember(rideId: string, userId: string, displayName: string, role: MemberRole): Promise<RideMemberRecord>;
  listMembers(rideId: string): Promise<RideMemberRecord[]>;
  listLatestLocations(rideId: string): Promise<LastLocationRecord[]>;
  listEvents(rideId: string): Promise<RideEventRecord[]>;
  getActiveRoute(rideId: string): Promise<RideRouteRecord | null>;
  getMaxRouteVersion(rideId: string): Promise<number>;
  insertRideRoute(input: InsertRideRouteInput): Promise<RideRouteRecord>;
  setActiveRouteVersion(rideId: string, version: number): Promise<void>;
  markRideActive(rideId: string): Promise<RideRecord>;
  searchPlaces(input: string, sessionToken: string): Promise<PlaceSuggestion[]>;
  getPlaceDetails(placeId: string, sessionToken: string): Promise<PlaceDetails>;
  computeRouteCandidates(
    origin: PlaceDetails,
    destination: PlaceDetails,
    travelMode: TravelMode,
  ): Promise<RouteCandidate[]>;
}

function asNonEmptyString(value: unknown): string | null {
  return typeof value === 'string' && value.trim().length > 0 ? value : null;
}

async function requireRide(deps: RideApiDeps, rideId: string): Promise<RideRecord> {
  const ride = await deps.getRideById(rideId);
  if (!ride || ride.status === 'ended') throw new RideApiError('ride_not_found');
  return ride;
}

async function requireMember(deps: RideApiDeps, rideId: string, userId: string): Promise<RideMemberRecord> {
  const member = await deps.getMember(rideId, userId);
  if (!member) throw new RideApiError('not_a_member');
  return member;
}

function requireLeader(ride: RideRecord, userId: string): void {
  if (ride.leaderUserId !== userId) throw new RideApiError('leader_only');
}

async function buildStatePayload(deps: RideApiDeps, ride: RideRecord, member: RideMemberRecord) {
  const [members, locations, events, activeRoute] = await Promise.all([
    deps.listMembers(ride.id),
    deps.listLatestLocations(ride.id),
    deps.listEvents(ride.id),
    deps.getActiveRoute(ride.id),
  ]);
  return { ride, activeRoute, members, locations, events, myMemberId: member.id };
}

async function handleCreate(deps: RideApiDeps, auth: AuthContext, body: Record<string, unknown>) {
  const displayName = asNonEmptyString(body.displayName);
  if (!displayName) throw new RideApiError('display_name_required');

  const created = await deps.createRide({
    leaderUserId: auth.userId,
    displayName,
    name: asNonEmptyString(body.name),
    originPlaceId: asNonEmptyString(body.originPlaceId),
    originName: asNonEmptyString(body.originName) ?? '',
    originLat: Number(body.originLat),
    originLng: Number(body.originLng),
    destinationPlaceId: asNonEmptyString(body.destinationPlaceId),
    destinationName: asNonEmptyString(body.destinationName) ?? '',
    destinationLat: Number(body.destinationLat),
    destinationLng: Number(body.destinationLng),
    travelMode: body.travelMode === 'TWO_WHEELER' ? 'TWO_WHEELER' : 'DRIVE',
    behindThresholdM: typeof body.behindThresholdM === 'number' ? body.behindThresholdM : 800,
  });

  return { ride: created.ride, member: created.member };
}

async function handlePreview(deps: RideApiDeps, body: Record<string, unknown>) {
  const code = asNonEmptyString(body.code);
  if (!code) throw new RideApiError('ride_not_found');
  const ride = await deps.getRideByCode(code);
  if (!ride || ride.status === 'ended') throw new RideApiError('ride_not_found');
  return { ride };
}

async function handleJoin(deps: RideApiDeps, auth: AuthContext, body: Record<string, unknown>) {
  const code = asNonEmptyString(body.code);
  if (!code) throw new RideApiError('ride_not_found');
  const ride = await deps.getRideByCode(code);
  if (!ride || ride.status === 'ended') throw new RideApiError('ride_not_found');

  let member = await deps.getMember(ride.id, auth.userId);
  if (!member) {
    const displayName = asNonEmptyString(body.displayName);
    if (!displayName) throw new RideApiError('display_name_required');
    const role: MemberRole = ride.leaderUserId === auth.userId ? 'leader' : 'rider';
    member = await deps.addMember(ride.id, auth.userId, displayName, role);
  }

  return buildStatePayload(deps, ride, member);
}

async function handleState(deps: RideApiDeps, auth: AuthContext, body: Record<string, unknown>) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError('ride_not_found');
  const ride = await requireRide(deps, rideId);
  const member = await requireMember(deps, ride.id, auth.userId);
  return buildStatePayload(deps, ride, member);
}

async function handleRouteOptions(deps: RideApiDeps, auth: AuthContext, body: Record<string, unknown>) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError('ride_not_found');
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);

  const origin: PlaceDetails = {
    placeId: ride.originPlaceId ?? '',
    name: ride.originName,
    lat: ride.originLat,
    lng: ride.originLng,
  };
  const destination: PlaceDetails = {
    placeId: ride.destinationPlaceId ?? '',
    name: ride.destinationName,
    lat: ride.destinationLat,
    lng: ride.destinationLng,
  };

  const candidates = await deps.computeRouteCandidates(origin, destination, ride.travelMode);
  return { candidates };
}

async function handleSelectRoute(deps: RideApiDeps, auth: AuthContext, body: Record<string, unknown>) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError('ride_not_found');
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);

  if (ride.status === 'active') {
    throw new RideApiError('active_route_change_not_enabled');
  }

  const candidate = body.candidate as Record<string, unknown> | undefined;
  if (
    !candidate ||
    typeof candidate.routeToken !== 'string' ||
    typeof candidate.encodedPolyline !== 'string' ||
    typeof candidate.distanceM !== 'number' ||
    typeof candidate.durationS !== 'number'
  ) {
    throw new RideApiError('route_candidate_required');
  }

  const nextVersion = (await deps.getMaxRouteVersion(ride.id)) + 1;

  const activeRoute = await deps.insertRideRoute({
    rideId: ride.id,
    version: nextVersion,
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

  await deps.setActiveRouteVersion(ride.id, nextVersion);

  return { activeRoute };
}

async function handleStart(deps: RideApiDeps, auth: AuthContext, body: Record<string, unknown>) {
  const rideId = asNonEmptyString(body.rideId);
  if (!rideId) throw new RideApiError('ride_not_found');
  const ride = await requireRide(deps, rideId);
  requireLeader(ride, auth.userId);

  if (ride.activeRouteVersion == null) {
    throw new RideApiError('route_required');
  }

  const updated = await deps.markRideActive(ride.id);
  return { ride: updated };
}

async function handlePlaceSearch(deps: RideApiDeps, body: Record<string, unknown>) {
  const input = asNonEmptyString(body.input);
  const sessionToken = asNonEmptyString(body.sessionToken);
  if (!input || !sessionToken) return { suggestions: [] };
  const suggestions = await deps.searchPlaces(input, sessionToken);
  return { suggestions };
}

async function handlePlaceDetails(deps: RideApiDeps, body: Record<string, unknown>) {
  const placeId = asNonEmptyString(body.placeId);
  const sessionToken = asNonEmptyString(body.sessionToken);
  if (!placeId || !sessionToken) throw new RideApiError('place_required');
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
      case 'create':
        return await handleCreate(deps, auth, body);
      case 'preview':
        return await handlePreview(deps, body);
      case 'join':
        return await handleJoin(deps, auth, body);
      case 'state':
        return await handleState(deps, auth, body);
      case 'route_options':
        return await handleRouteOptions(deps, auth, body);
      case 'select_route':
        return await handleSelectRoute(deps, auth, body);
      case 'start':
        return await handleStart(deps, auth, body);
      case 'place_search':
        return await handlePlaceSearch(deps, body);
      case 'place_details':
        return await handlePlaceDetails(deps, body);
      default:
        return { error: 'unknown_action' };
    }
  } catch (error) {
    if (error instanceof RideApiError) {
      return { error: error.code };
    }
    console.error('ride-api unhandled error', error);
    return { error: 'server_error' };
  }
}

// ---- HTTP entrypoint below. Not exercised by `deno test`; only runs when this file
// is the Deno program entry (`import.meta.main`), so importing it for unit tests never
// starts a server or touches env/network. Unverified against a live Supabase project. ----

function generateRideCode(): string {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no ambiguous 0/O/1/I
  const segment = (length: number) =>
    Array.from({ length }, () => alphabet[Math.floor(Math.random() * alphabet.length)]).join('');
  return `${segment(4)}-${segment(4)}`;
}

function jsonResponse(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

// deno-lint-ignore no-explicit-any
function createSupabaseRideApiDeps(supabase: any, googleApiKey: string): RideApiDeps {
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
    travelMode: (row.travel_mode as TravelMode) ?? 'DRIVE',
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
    travelMode: (row.travel_mode as TravelMode) ?? 'DRIVE',
    createdBy: row.created_by as string,
    createdAt: row.created_at as string,
  });

  return {
    async createRide(input) {
      const { data: rideRow, error: rideError } = await supabase
        .from('rides')
        .insert({
          code: generateRideCode(),
          name: input.name,
          leader_user_id: input.leaderUserId,
          origin_place_id: input.originPlaceId,
          origin_name: input.originName,
          origin_lat: input.originLat,
          origin_lng: input.originLng,
          destination_place_id: input.destinationPlaceId,
          destination_name: input.destinationName,
          destination_lat: input.destinationLat,
          destination_lng: input.destinationLng,
          travel_mode: input.travelMode,
          behind_threshold_m: input.behindThresholdM,
        })
        .select()
        .single();
      if (rideError) throw rideError;

      const ride = mapRide(rideRow);
      const { data: memberRow, error: memberError } = await supabase
        .from('ride_members')
        .insert({
          ride_id: ride.id,
          user_id: input.leaderUserId,
          display_name: input.displayName,
          role: 'leader',
        })
        .select()
        .single();
      if (memberError) throw memberError;

      const member = mapMember(memberRow);
      await supabase.from('ride_access').insert({
        ride_id: ride.id,
        user_id: input.leaderUserId,
        member_id: member.id,
      });

      return { ride, member };
    },

    async getRideByCode(code) {
      const { data, error } = await supabase.from('rides').select().eq('code', code).maybeSingle();
      if (error) throw error;
      return data ? mapRide(data) : null;
    },

    async getRideById(rideId) {
      const { data, error } = await supabase.from('rides').select().eq('id', rideId).maybeSingle();
      if (error) throw error;
      return data ? mapRide(data) : null;
    },

    async getMember(rideId, userId) {
      const { data, error } = await supabase
        .from('ride_members')
        .select()
        .eq('ride_id', rideId)
        .eq('user_id', userId)
        .maybeSingle();
      if (error) throw error;
      return data ? mapMember(data) : null;
    },

    async addMember(rideId, userId, displayName, role) {
      const { data, error } = await supabase
        .from('ride_members')
        .insert({ ride_id: rideId, user_id: userId, display_name: displayName, role })
        .select()
        .single();
      if (error) throw error;
      const member = mapMember(data);
      await supabase.from('ride_access').insert({ ride_id: rideId, user_id: userId, member_id: member.id });
      return member;
    },

    async listMembers(rideId) {
      const { data, error } = await supabase.from('ride_members').select().eq('ride_id', rideId);
      if (error) throw error;
      return (data ?? []).map(mapMember);
    },

    async listLatestLocations(rideId) {
      const { data, error } = await supabase.from('last_locations').select().eq('ride_id', rideId);
      if (error) throw error;
      return (data ?? []).map((row: Record<string, unknown>) => ({
        rideId: row.ride_id as string,
        memberId: row.member_id as string,
        latitude: row.latitude as number,
        longitude: row.longitude as number,
        recordedAt: row.recorded_at as string,
      }));
    },

    async listEvents(rideId) {
      const { data, error } = await supabase.from('ride_events').select().eq('ride_id', rideId);
      if (error) throw error;
      return (data ?? []).map((row: Record<string, unknown>) => ({
        id: row.id as string,
        rideId: row.ride_id as string,
        memberId: row.member_id as string,
        type: row.type as string,
        status: row.status as string,
        createdAt: row.created_at as string,
      }));
    },

    async getActiveRoute(rideId) {
      const ride = await this.getRideById(rideId);
      if (!ride || ride.activeRouteVersion == null) return null;
      const { data, error } = await supabase
        .from('ride_routes')
        .select()
        .eq('ride_id', rideId)
        .eq('version', ride.activeRouteVersion)
        .maybeSingle();
      if (error) throw error;
      return data ? mapRoute(data) : null;
    },

    async getMaxRouteVersion(rideId) {
      const { data, error } = await supabase
        .from('ride_routes')
        .select('version')
        .eq('ride_id', rideId)
        .order('version', { ascending: false })
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      return data ? (data.version as number) : 0;
    },

    async insertRideRoute(input) {
      const { data, error } = await supabase
        .from('ride_routes')
        .insert({
          ride_id: input.rideId,
          version: input.version,
          route_token: input.routeToken,
          encoded_polyline: input.encodedPolyline,
          distance_m: input.distanceM,
          duration_s: input.durationS,
          origin_place_id: input.originPlaceId,
          origin_name: input.originName,
          origin_lat: input.originLat,
          origin_lng: input.originLng,
          destination_place_id: input.destinationPlaceId,
          destination_name: input.destinationName,
          destination_lat: input.destinationLat,
          destination_lng: input.destinationLng,
          travel_mode: input.travelMode,
          created_by: input.createdBy,
        })
        .select()
        .single();
      if (error) throw error;
      return mapRoute(data);
    },

    async setActiveRouteVersion(rideId, version) {
      const { error } = await supabase.from('rides').update({ active_route_version: version }).eq('id', rideId);
      if (error) throw error;
    },

    async markRideActive(rideId) {
      const { data, error } = await supabase
        .from('rides')
        .update({ status: 'active', started_at: new Date().toISOString() })
        .eq('id', rideId)
        .select()
        .single();
      if (error) throw error;
      return mapRide(data);
    },

    searchPlaces: (input, sessionToken) => searchPlaces(input, sessionToken, googleApiKey),
    getPlaceDetails: (placeId, sessionToken) => getPlace(placeId, sessionToken, googleApiKey),
    computeRouteCandidates: (origin, destination, travelMode) =>
      computeRouteCandidates(origin, destination, travelMode, googleApiKey),
  };
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => {
    try {
      const authHeader = req.headers.get('Authorization');
      if (!authHeader) return jsonResponse({ error: 'unauthorized' }, 401);

      const supabaseUrl = Deno.env.get('SUPABASE_URL');
      const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
      const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
      const googleApiKey = Deno.env.get('GOOGLE_WEB_SERVICES_API_KEY');
      if (!supabaseUrl || !serviceRoleKey || !anonKey) {
        throw new Error('Supabase server environment is not configured');
      }
      if (!googleApiKey) {
        throw new Error('GOOGLE_WEB_SERVICES_API_KEY is not configured');
      }

      const { createClient } = await import('https://esm.sh/@supabase/supabase-js@2.45.4');
      const callerClient = createClient(supabaseUrl, anonKey, {
        global: { headers: { Authorization: authHeader } },
      });
      const { data: userData, error: userError } = await callerClient.auth.getUser();
      if (userError || !userData.user) return jsonResponse({ error: 'unauthorized' }, 401);

      const body = await req.json().catch(() => ({}));
      const serviceClient = createClient(supabaseUrl, serviceRoleKey);
      const deps = createSupabaseRideApiDeps(serviceClient, googleApiKey);

      const result = await handleRideApiAction(deps, { userId: userData.user.id }, body);
      return jsonResponse(result, result.error ? 400 : 200);
    } catch (error) {
      console.error('ride-api request failed', error);
      return jsonResponse({ error: 'server_error' }, 500);
    }
  });
}
