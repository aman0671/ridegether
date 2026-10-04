-- Restore the route-selection RPC used by ride-api-v2. The function existed in
-- the legacy deployment script but was missing from the reproducible migration
-- chain, causing a clean local database to return server_error for select_route.

create or replace function public.ride_api_v2_select_route(
  p_ride_id uuid,
  p_user_id uuid,
  p_route_token text,
  p_encoded_polyline text,
  p_distance_m integer,
  p_duration_s integer
)
returns setof public.ride_routes
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  r public.rides;
  next_version integer;
  selected public.ride_routes;
begin
  select * into r
  from public.rides
  where id = p_ride_id
  for update;

  if not found or r.status = 'ended' then
    raise exception 'ride_not_found';
  end if;
  if p_user_id is null or r.leader_user_id is distinct from p_user_id then
    raise exception 'leader_only';
  end if;
  if r.status <> 'waiting' then
    raise exception 'active_route_change_not_enabled';
  end if;

  select coalesce(max(version), 0) + 1
  into next_version
  from public.ride_routes
  where ride_id = p_ride_id;

  insert into public.ride_routes (
    ride_id,
    version,
    route_token,
    encoded_polyline,
    distance_m,
    duration_s,
    origin_place_id,
    origin_name,
    origin_lat,
    origin_lng,
    destination_place_id,
    destination_name,
    destination_lat,
    destination_lng,
    travel_mode,
    created_by
  )
  values (
    r.id,
    next_version,
    p_route_token,
    p_encoded_polyline,
    p_distance_m,
    p_duration_s,
    r.origin_place_id,
    r.origin_name,
    r.origin_lat,
    r.origin_lng,
    r.destination_place_id,
    r.destination_name,
    r.destination_lat,
    r.destination_lng,
    r.travel_mode,
    p_user_id
  )
  returning * into selected;

  update public.rides
  set active_route_version = next_version
  where id = p_ride_id;

  return next selected;
end
$function$;

revoke all on function public.ride_api_v2_select_route(
  uuid, uuid, text, text, integer, integer
) from public, anon, authenticated;

grant execute on function public.ride_api_v2_select_route(
  uuid, uuid, text, text, integer, integer
) to service_role;
