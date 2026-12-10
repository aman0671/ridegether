alter table public.ride_routes
  add column if not exists waypoints jsonb not null default '[]'::jsonb;

alter table public.ride_routes
  add constraint ride_routes_waypoints_array_check
  check (
    jsonb_typeof(waypoints) = 'array'
    and case
      when jsonb_typeof(waypoints) = 'array'
        then jsonb_array_length(waypoints) <= 8
      else false
    end
  );

create or replace function public.ride_api_v2_replace_active_route(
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
    "destinationLng" double precision, "waypoints" jsonb
  );
  candidate."waypoints" := coalesce(candidate."waypoints", '[]'::jsonb);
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
  if jsonb_typeof(candidate."waypoints") is distinct from 'array' then
    raise exception 'invalid_waypoints';
  end if;
  if jsonb_array_length(candidate."waypoints") > 8 then
    raise exception 'invalid_waypoints';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(candidate."waypoints") as waypoint(value)
    where jsonb_typeof(waypoint.value) is distinct from 'object'
      or nullif(btrim(waypoint.value ->> 'placeId'), '') is null
      or nullif(btrim(waypoint.value ->> 'name'), '') is null
      or jsonb_typeof(waypoint.value -> 'lat') is distinct from 'number'
      or jsonb_typeof(waypoint.value -> 'lng') is distinct from 'number'
      or case
        when jsonb_typeof(waypoint.value -> 'lat') = 'number'
          then not coalesce((waypoint.value ->> 'lat')::double precision between -90 and 90, false)
        else true
      end
      or case
        when jsonb_typeof(waypoint.value -> 'lng') = 'number'
          then not coalesce((waypoint.value ->> 'lng')::double precision between -180 and 180, false)
        else true
      end
  ) then
    raise exception 'invalid_waypoints';
  end if;

  select coalesce(max(version), 0) + 1 into next_version
  from public.ride_routes where ride_id = p_ride_id;

  insert into public.ride_routes (
    ride_id, version, route_token, encoded_polyline, distance_m, duration_s,
    origin_name, origin_lat, origin_lng, destination_place_id, destination_name,
    destination_lat, destination_lng, travel_mode, created_by,
    replacement_operation_id, replacement_request_hash, waypoints
  ) values (
    p_ride_id, next_version, candidate."routeToken", candidate."encodedPolyline",
    candidate."distanceM", candidate."durationS", 'Current location',
    candidate."originLat", candidate."originLng",
    nullif(btrim(candidate."destinationPlaceId"), ''), candidate."destinationName",
    candidate."destinationLat", candidate."destinationLng", ride.travel_mode,
    p_user_id, p_operation_id, p_request_hash, candidate."waypoints"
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

create function public.ride_api_v2_select_route(
  p_ride_id uuid,
  p_user_id uuid,
  p_route_token text,
  p_encoded_polyline text,
  p_distance_m integer,
  p_duration_s integer,
  p_waypoints jsonb
)
returns setof public.ride_routes
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  ride public.rides;
  selected public.ride_routes;
  next_version integer;
  waypoints jsonb := coalesce(p_waypoints, '[]'::jsonb);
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
  if ride.status <> 'waiting' then
    raise exception 'active_route_change_not_enabled';
  end if;
  if jsonb_typeof(waypoints) is distinct from 'array' then
    raise exception 'invalid_waypoints';
  end if;
  if jsonb_array_length(waypoints) > 8 then
    raise exception 'invalid_waypoints';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(waypoints) as waypoint(value)
    where jsonb_typeof(waypoint.value) is distinct from 'object'
      or nullif(btrim(waypoint.value ->> 'placeId'), '') is null
      or length(waypoint.value ->> 'placeId') > 256
      or nullif(btrim(waypoint.value ->> 'name'), '') is null
      or length(waypoint.value ->> 'name') > 120
      or jsonb_typeof(waypoint.value -> 'lat') is distinct from 'number'
      or jsonb_typeof(waypoint.value -> 'lng') is distinct from 'number'
      or case
        when jsonb_typeof(waypoint.value -> 'lat') = 'number'
          then not coalesce((waypoint.value ->> 'lat')::double precision between -90 and 90, false)
        else true
      end
      or case
        when jsonb_typeof(waypoint.value -> 'lng') = 'number'
          then not coalesce((waypoint.value ->> 'lng')::double precision between -180 and 180, false)
        else true
      end
  ) then
    raise exception 'invalid_waypoints';
  end if;
  if nullif(btrim(p_route_token), '') is null
    or nullif(btrim(p_encoded_polyline), '') is null
    or coalesce(p_distance_m, 0) <= 0
    or coalesce(p_duration_s, 0) <= 0 then
    raise exception 'route_candidate_required';
  end if;

  select coalesce(max(version), 0) + 1 into next_version
  from public.ride_routes where ride_id = p_ride_id;

  insert into public.ride_routes (
    ride_id, version, route_token, encoded_polyline, distance_m, duration_s,
    origin_place_id, origin_name, origin_lat, origin_lng,
    destination_place_id, destination_name, destination_lat, destination_lng,
    travel_mode, created_by, waypoints
  ) values (
    ride.id, next_version, p_route_token, p_encoded_polyline, p_distance_m,
    p_duration_s, ride.origin_place_id, ride.origin_name, ride.origin_lat,
    ride.origin_lng, ride.destination_place_id, ride.destination_name,
    ride.destination_lat, ride.destination_lng, ride.travel_mode, p_user_id,
    waypoints
  ) returning * into selected;

  update public.rides
  set active_route_version = next_version
  where id = p_ride_id;

  return next selected;
end
$function$;

revoke all on function public.ride_api_v2_select_route(
  uuid, uuid, text, text, integer, integer, jsonb
) from public, anon, authenticated;

grant execute on function public.ride_api_v2_select_route(
  uuid, uuid, text, text, integer, integer, jsonb
) to service_role;
