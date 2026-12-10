create or replace function private.validate_stop_metadata()
returns trigger language plpgsql security invoker set search_path='' as $function$
declare stop jsonb; proposal public.ride_route_proposals; count_stops integer;
begin
  for stop in select value from jsonb_array_elements(new.waypoints) loop
    if exists(select 1 from jsonb_object_keys(stop) key where key not in ('placeId','name','lat','lng','stopType','category','dwellS','notes','etaS'))
      or (stop ? 'stopType' and (jsonb_typeof(stop->'stopType') is distinct from 'string' or stop->>'stopType' not in ('planned_stop','along_route_stop')))
      or (stop ? 'category' and (jsonb_typeof(stop->'category') is distinct from 'string' or stop->>'category' not in ('fuel','food','rest','meetup','sightseeing','other')))
      or (stop ? 'notes' and (jsonb_typeof(stop->'notes') is distinct from 'string' or length(stop->>'notes')>160)) then raise exception 'invalid_waypoints'; end if;
    if stop ? 'dwellS' then
      if jsonb_typeof(stop->'dwellS') is distinct from 'number' then raise exception 'invalid_waypoints'; end if;
      if (stop->>'dwellS')::numeric<0 or (stop->>'dwellS')::numeric>7200
        or (stop->>'dwellS')::numeric<>floor((stop->>'dwellS')::numeric) then raise exception 'invalid_waypoints'; end if;
    end if;
    if stop ? 'etaS' then
      if jsonb_typeof(stop->'etaS') is distinct from 'number' then raise exception 'invalid_waypoints'; end if;
      if (stop->>'etaS')::numeric<0 or (stop->>'etaS')::numeric>604800
        or (stop->>'etaS')::numeric<>floor((stop->>'etaS')::numeric) then raise exception 'invalid_waypoints'; end if;
    end if;
  end loop;
  if new.replacement_operation_id is not null then
    select * into proposal from public.ride_route_proposals where id=new.replacement_operation_id and kind='along_route_stop' and status='approved';
    if found then
      count_stops := jsonb_array_length(new.waypoints);
      if count_stops=0 or new.waypoints->(count_stops-1)->>'placeId' is distinct from proposal.place->>'placeId' then raise exception 'invalid_waypoints'; end if;
      new.waypoints := jsonb_set(new.waypoints,array[(count_stops-1)::text,'stopType'],to_jsonb('along_route_stop'::text),true);
    end if;
  end if;
  return new;
end;
$function$;
revoke all on function private.validate_stop_metadata() from public,anon,authenticated;
grant execute on function private.validate_stop_metadata() to service_role;

create function private.apply_route_stop_etas(p_waypoints jsonb, p_etas jsonb)
returns jsonb language plpgsql immutable security invoker set search_path = '' as $function$
declare result jsonb := '[]'::jsonb; waypoint record; eta jsonb; eta_s integer; previous_eta_s integer := -1;
begin
  if jsonb_typeof(p_waypoints) is distinct from 'array'
    or jsonb_typeof(p_etas) is distinct from 'array'
    or jsonb_array_length(p_waypoints) <> jsonb_array_length(p_etas) then
    raise exception 'invalid_waypoint_etas';
  end if;
  for waypoint in select value, ordinal from jsonb_array_elements(p_waypoints) with ordinality stops(value,ordinal) loop
    eta := p_etas->(waypoint.ordinal::integer-1);
    if jsonb_typeof(eta) = 'null' then
      result := result || jsonb_build_array(waypoint.value-'etaS');
    else
      if jsonb_typeof(eta) is distinct from 'number'
        or (eta#>>'{}')::numeric < 0 or (eta#>>'{}')::numeric > 604800
        or (eta#>>'{}')::numeric <> floor((eta#>>'{}')::numeric) then
        raise exception 'invalid_waypoint_etas';
      end if;
      eta_s := (eta#>>'{}')::integer;
      if eta_s < previous_eta_s then raise exception 'invalid_waypoint_etas'; end if;
      previous_eta_s := eta_s;
      result := result || jsonb_build_array(jsonb_set(waypoint.value,'{etaS}',eta,true));
    end if;
  end loop;
  return result;
end;
$function$;
revoke all on function private.apply_route_stop_etas(jsonb,jsonb) from public,anon,authenticated;
grant execute on function private.apply_route_stop_etas(jsonb,jsonb) to service_role;

create function public.ride_api_v2_approve_route_proposal_with_stop_etas(
  p_ride_id uuid,p_user_id uuid,p_proposal_id uuid,p_request_hash text,p_route jsonb,p_waypoint_etas_s jsonb
)
returns jsonb language plpgsql security invoker set search_path = '' as $function$
declare proposal public.ride_route_proposals; result jsonb; selected public.ride_routes; was_approved boolean;
begin
  perform 1 from public.rides where id=p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  select * into proposal from public.ride_route_proposals
    where id=p_proposal_id and ride_id=p_ride_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  was_approved := proposal.status='approved';
  if not was_approved and (jsonb_typeof(p_route->'waypoints') is distinct from 'array'
    or jsonb_typeof(p_waypoint_etas_s) is distinct from 'array'
    or jsonb_array_length(p_route->'waypoints') <> jsonb_array_length(p_waypoint_etas_s)) then
    raise exception 'invalid_waypoint_etas';
  end if;

  result := public.ride_api_v2_approve_route_proposal(
    p_ride_id,p_user_id,p_proposal_id,p_request_hash,p_route
  );
  if was_approved or result ? 'error' then return result; end if;

  update public.ride_routes
    set waypoints=private.apply_route_stop_etas(waypoints,p_waypoint_etas_s)
    where ride_id=p_ride_id and version=(result->'activeRoute'->>'version')::integer
    returning * into selected;
  if not found then raise exception 'route_required'; end if;
  return jsonb_set(result,'{activeRoute}',to_jsonb(selected),true);
end;
$function$;
revoke all on function public.ride_api_v2_approve_route_proposal_with_stop_etas(uuid,uuid,uuid,text,jsonb,jsonb)
  from public,anon,authenticated;
grant execute on function public.ride_api_v2_approve_route_proposal_with_stop_etas(uuid,uuid,uuid,text,jsonb,jsonb)
  to service_role;