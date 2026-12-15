create function private.assert_route_replacement_stop_progress(
  p_ride_id uuid, p_route_version integer, p_route jsonb
)
returns void language plpgsql security invoker set search_path = '' as $function$
declare
  progress public.ride_route_progress;
  current_stops jsonb;
  candidate_stops jsonb;
  expected numeric;
  snapshot_required boolean;
begin
  select * into progress from public.ride_route_progress where ride_id = p_ride_id;
  if progress.status = 'waiting' then
    raise exception 'stop_waiting';
  end if;

  select waypoints into current_stops from public.ride_routes
    where ride_id = p_ride_id and version = p_route_version;
  candidate_stops := p_route->'waypoints';
  snapshot_required := coalesce(jsonb_array_length(current_stops), 0) > 0;
  if jsonb_typeof(candidate_stops) = 'array' then
    snapshot_required := snapshot_required or jsonb_array_length(candidate_stops) > 0;
  end if;

  if not coalesce(p_route ? 'expectedStopIndex', false) then
    if snapshot_required then raise exception 'stop_progress_changed'; end if;
    return;
  end if;
  if jsonb_typeof(p_route->'expectedStopIndex') is distinct from 'number' then
    raise exception 'stop_progress_changed';
  end if;
  expected := (p_route->>'expectedStopIndex')::numeric;
  if expected < 0 or expected > 8 or expected <> floor(expected)
    or progress.route_version is distinct from p_route_version
    or progress.next_stop_index is distinct from expected then
    raise exception 'stop_progress_changed';
  end if;
end;
$function$;

revoke all on function private.assert_route_replacement_stop_progress(uuid, integer, jsonb)
  from public, anon, authenticated;
grant execute on function private.assert_route_replacement_stop_progress(uuid, integer, jsonb)
  to service_role;

do $migration$
declare
  definition text;
  updated text;
begin
  select pg_get_functiondef('public.ride_api_v2_replace_active_route(uuid,uuid,integer,uuid,text,jsonb)'::regprocedure)
    into definition;
  definition := replace(definition, E'\r\n', E'\n');
  updated := replace(definition,
    E'  if jsonb_typeof(p_route) is distinct from ''object'' then\n    raise exception ''route_candidate_required'';\n  end if;',
    E'  perform private.assert_route_replacement_stop_progress(p_ride_id, ride.active_route_version, p_route);\n  if jsonb_typeof(p_route) is distinct from ''object'' then\n    raise exception ''route_candidate_required'';\n  end if;');
  if updated = definition then raise exception 'replacement_guard_insertion_failed'; end if;
  execute updated;

  select pg_get_functiondef('public.ride_api_v2_approve_route_proposal(uuid,uuid,uuid,text,jsonb)'::regprocedure)
    into definition;
  definition := replace(definition, E'\r\n', E'\n');
  updated := replace(definition,
    E'  if not found then raise exception ''route_required''; end if;\n  select coalesce(next_stop_index,0) into next_stop',
    E'  if not found then raise exception ''route_required''; end if;\n  perform private.assert_route_replacement_stop_progress(p_ride_id, ride.active_route_version, p_route);\n  select coalesce(next_stop_index,0) into next_stop');
  if updated = definition then raise exception 'proposal_guard_insertion_failed'; end if;
  execute updated;
end;
$migration$;