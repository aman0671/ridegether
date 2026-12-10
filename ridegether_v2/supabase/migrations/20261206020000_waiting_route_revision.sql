create function public.ride_api_v2_select_route(
  p_ride_id uuid, p_user_id uuid, p_route_token text, p_encoded_polyline text,
  p_distance_m integer, p_duration_s integer, p_waypoints jsonb,
  p_expected_route_version integer
)
returns setof public.ride_routes
language plpgsql security invoker set search_path = ''
as $function$
declare ride public.rides;
begin
  select * into ride from public.rides where id=p_ride_id for update;
  if not found or ride.status='ended' then raise exception 'ride_not_found'; end if;
  if ride.leader_user_id is distinct from p_user_id then raise exception 'leader_only'; end if;
  if ride.status<>'waiting' then raise exception 'active_route_change_not_enabled'; end if;
  if p_expected_route_version is null or p_expected_route_version<1
    or ride.active_route_version is distinct from p_expected_route_version then
    raise exception 'route_version_mismatch';
  end if;
  return query select * from public.ride_api_v2_select_route(
    p_ride_id,p_user_id,p_route_token,p_encoded_polyline,p_distance_m,p_duration_s,p_waypoints
  );
end;
$function$;
revoke all on function public.ride_api_v2_select_route(uuid,uuid,text,text,integer,integer,jsonb,integer)
from public,anon,authenticated;
grant execute on function public.ride_api_v2_select_route(uuid,uuid,text,text,integer,integer,jsonb,integer)
to service_role;