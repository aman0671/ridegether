alter table public.ride_routes
  add column replacement_operation_id uuid,
  add column replacement_request_hash text,
  add constraint ride_routes_replacement_identity_check check (
    (replacement_operation_id is null and replacement_request_hash is null)
    or (
      replacement_operation_id is not null
      and replacement_request_hash is not null
      and replacement_request_hash ~ '^[0-9a-f]{64}$'
    )
  );

create unique index ride_routes_replacement_operation_idx
  on public.ride_routes (ride_id, replacement_operation_id)
  where replacement_operation_id is not null;

-- The Edge Function supplies server-validated preview data and derives the
-- request hash from the confirmed selection. Clients cannot call this RPC.
create function public.ride_api_v2_replace_active_route(
  p_ride_id uuid,
  p_user_id uuid,
  p_expected_version integer,
  p_operation_id uuid,
  p_request_hash text,
  p_route jsonb
)
returns setof public.ride_routes
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  ride public.rides;
  selected public.ride_routes;
  candidate record;
  next_version integer;
begin
  select * into ride
  from public.rides
  where id = p_ride_id
  for update;

  if not found or ride.status = 'ended' then
    raise exception 'ride_not_found';
  end if;
  if p_user_id is null or ride.leader_user_id is distinct from p_user_id then
    raise exception 'leader_only';
  end if;
  if not exists (
    select 1 from public.ride_members
    where ride_id = p_ride_id and user_id = p_user_id
      and role = 'leader' and left_at is null
  ) then
    raise exception 'not_a_member';
  end if;
  if ride.status <> 'active' then
    raise exception 'ride_not_active';
  end if;
  if p_operation_id is null or p_request_hash is null
    or p_request_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_operation_id';
  end if;

  select * into selected
  from public.ride_routes
  where ride_id = p_ride_id and replacement_operation_id = p_operation_id;

  if found then
    if selected.created_by is distinct from p_user_id
      or selected.replacement_request_hash is distinct from p_request_hash then
      raise exception 'operation_id_conflict';
    end if;
    return next selected;
    return;
  end if;

  if ride.active_route_version is null then
    raise exception 'route_required';
  end if;
  if ride.active_route_version is distinct from p_expected_version then
    raise exception 'route_version_mismatch';
  end if;
  if jsonb_typeof(p_route) is distinct from 'object' then
    raise exception 'route_candidate_required';
  end if;

  select * into candidate from jsonb_to_record(p_route) as input (
    "routeToken" text, "encodedPolyline" text, "distanceM" integer,
    "durationS" integer, "originLat" double precision,
    "originLng" double precision, "destinationPlaceId" text,
    "destinationName" text, "destinationLat" double precision,
    "destinationLng" double precision
  );
  if nullif(btrim(candidate."routeToken"), '') is null
    or nullif(btrim(candidate."encodedPolyline"), '') is null
    or coalesce(candidate."distanceM", 0) <= 0
    or coalesce(candidate."durationS", 0) <= 0
    or nullif(btrim(candidate."destinationName"), '') is null
    or not coalesce(candidate."originLat" between -90 and 90, false)
    or not coalesce(candidate."originLng" between -180 and 180, false)
    or not coalesce(candidate."destinationLat" between -90 and 90, false)
    or not coalesce(candidate."destinationLng" between -180 and 180, false) then
    raise exception 'route_candidate_required';
  end if;

  select coalesce(max(version), 0) + 1 into next_version
  from public.ride_routes where ride_id = p_ride_id;

  insert into public.ride_routes (
    ride_id, version, route_token, encoded_polyline, distance_m, duration_s,
    origin_name, origin_lat, origin_lng, destination_place_id, destination_name,
    destination_lat, destination_lng, travel_mode, created_by,
    replacement_operation_id, replacement_request_hash
  ) values (
    p_ride_id, next_version, candidate."routeToken", candidate."encodedPolyline",
    candidate."distanceM", candidate."durationS", 'Current location',
    candidate."originLat", candidate."originLng",
    nullif(btrim(candidate."destinationPlaceId"), ''), candidate."destinationName",
    candidate."destinationLat", candidate."destinationLng", ride.travel_mode,
    p_user_id, p_operation_id, p_request_hash
  ) returning * into selected;

  update public.rides
  set active_route_version = next_version,
    destination_place_id = selected.destination_place_id,
    destination_name = selected.destination_name,
    destination_lat = selected.destination_lat,
    destination_lng = selected.destination_lng
  where id = p_ride_id;

  return next selected;
end
$function$;

revoke all on function public.ride_api_v2_replace_active_route(
  uuid, uuid, integer, uuid, text, jsonb
) from public, anon, authenticated;

grant execute on function public.ride_api_v2_replace_active_route(
  uuid, uuid, integer, uuid, text, jsonb
) to service_role;
