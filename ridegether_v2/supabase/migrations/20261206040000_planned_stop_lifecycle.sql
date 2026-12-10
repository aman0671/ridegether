create table public.ride_stop_lifecycle (
  ride_id uuid not null references public.rides(id) on delete cascade,
  route_version integer not null check(route_version>0),
  stop_index integer not null check(stop_index between 0 and 7),
  status text not null default 'planned' check(status in ('planned','waiting','completed','skipped','cancelled')),
  waiting_started_at timestamptz,
  ended_at timestamptz,
  primary key(ride_id,route_version,stop_index),
  foreign key(ride_id,route_version) references public.ride_routes(ride_id,version) on delete cascade
);
alter table public.ride_stop_lifecycle enable row level security;
revoke all on public.ride_stop_lifecycle from public,anon,authenticated;
grant select,insert,update,delete on public.ride_stop_lifecycle to service_role;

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
create trigger validate_stop_metadata before insert on public.ride_routes for each row execute function private.validate_stop_metadata();

create function private.initialize_stop_lifecycle()
returns trigger language plpgsql security invoker set search_path='' as $function$
begin
  insert into public.ride_stop_lifecycle(ride_id,route_version,stop_index)
  select new.ride_id,new.version,(ordinal-1)::integer from jsonb_array_elements(new.waypoints) with ordinality stop(value,ordinal);
  return new;
end;
$function$;
revoke all on function private.initialize_stop_lifecycle() from public,anon,authenticated;
grant execute on function private.initialize_stop_lifecycle() to service_role;
create trigger initialize_stop_lifecycle after insert on public.ride_routes for each row execute function private.initialize_stop_lifecycle();
insert into public.ride_stop_lifecycle(ride_id,route_version,stop_index)
select r.ride_id,r.version,(stop.ordinal-1)::integer from public.ride_routes r cross join lateral jsonb_array_elements(r.waypoints) with ordinality stop(value,ordinal);

create function private.stop_lifecycle_summary(p_ride_id uuid,p_version integer)
returns jsonb language plpgsql stable security invoker set search_path='' as $function$
declare states jsonb; progress public.ride_route_progress; dwell integer; ready_at timestamptz;
  started_at timestamptz; active_count integer; arrived_count integer; departure timestamptz;
begin
  select coalesce(jsonb_agg(jsonb_build_object('stopIndex',s.stop_index,'status',s.status,'waitingStartedAt',s.waiting_started_at,'endedAt',s.ended_at) order by s.stop_index),'[]'::jsonb)
  into states from public.ride_stop_lifecycle s where s.ride_id=p_ride_id and s.route_version=p_version;
  select * into progress from public.ride_route_progress where ride_id=p_ride_id and route_version=p_version;
  select coalesce((waypoints->progress.next_stop_index->>'dwellS')::integer,0) into dwell from public.ride_routes where ride_id=p_ride_id and version=p_version;
  if coalesce(dwell,0)>0 and progress.status='waiting' then
    select waiting_started_at into started_at from public.ride_stop_lifecycle where ride_id=p_ride_id and route_version=p_version and stop_index=progress.next_stop_index;
    select count(*) into active_count from public.ride_members where ride_id=p_ride_id and left_at is null;
    select count(distinct a.member_id),max(a.arrived_at) into arrived_count,ready_at from public.ride_waypoint_arrivals a
      join public.ride_members m on m.id=a.member_id and m.left_at is null
      where a.ride_id=p_ride_id and a.route_version=p_version and a.stop_index=progress.next_stop_index;
    if active_count>0 and arrived_count>=active_count then departure := ready_at+make_interval(secs=>dwell); end if;
  end if;
  return jsonb_build_object('stopStates',states) ||
    case when started_at is null then '{}'::jsonb else jsonb_build_object('waitingSince',started_at) end ||
    case when departure is null then '{}'::jsonb else jsonb_build_object('minimumDepartureAt',departure) end;
end;
$function$;
revoke all on function private.stop_lifecycle_summary(uuid,integer) from public,anon,authenticated;
grant execute on function private.stop_lifecycle_summary(uuid,integer) to service_role;

alter function public.ride_api_v2_get_route_progress(uuid,integer) rename to ride_api_v2_get_route_progress_without_timing;
create function public.ride_api_v2_get_route_progress(p_ride_id uuid,p_route_version integer)
returns jsonb language sql stable security invoker set search_path='' as $function$
  select public.ride_api_v2_get_route_progress_without_timing(p_ride_id,p_route_version) || private.stop_lifecycle_summary(p_ride_id,p_route_version);
$function$;
revoke all on function public.ride_api_v2_get_route_progress(uuid,integer) from public,anon,authenticated;
grant execute on function public.ride_api_v2_get_route_progress(uuid,integer) to service_role;

alter function public.ride_api_v2_update_route_progress(uuid,uuid,integer,integer,text,uuid,text) rename to ride_api_v2_update_route_progress_without_dwell;
create or replace function public.ride_api_v2_update_route_progress(
  p_ride_id uuid,p_user_id uuid,p_route_version integer,p_stop_index integer,p_action text,p_operation_id uuid,p_request_hash text
)
returns jsonb language plpgsql security invoker set search_path='' as $function$
declare progress_result jsonb; was_replay boolean; dwell integer; ready_at timestamptz;
begin
  perform 1 from public.rides where id=p_ride_id for update;
  select exists(select 1 from public.ride_route_progress_operations where ride_id=p_ride_id and operation_id=p_operation_id) into was_replay;
  progress_result := public.ride_api_v2_update_route_progress_without_dwell(p_ride_id,p_user_id,p_route_version,p_stop_index,p_action,p_operation_id,p_request_hash);
  if was_replay then return progress_result; end if;
  if p_action='resume' then
    select coalesce((waypoints->p_stop_index->>'dwellS')::integer,0) into dwell from public.ride_routes where ride_id=p_ride_id and version=p_route_version;
    select max(a.arrived_at) into ready_at from public.ride_waypoint_arrivals a join public.ride_members m on m.id=a.member_id and m.left_at is null
      where a.ride_id=p_ride_id and a.route_version=p_route_version and a.stop_index=p_stop_index;
    if coalesce(dwell,0)>0 and clock_timestamp()<ready_at+make_interval(secs=>dwell) then raise exception 'stop_dwell_not_complete'; end if;
  end if;
  insert into public.ride_stop_lifecycle(ride_id,route_version,stop_index,status,waiting_started_at,ended_at)
  values(p_ride_id,p_route_version,p_stop_index,case p_action when 'arrive' then 'waiting' when 'resume' then 'completed' else 'skipped' end,
    case when p_action='arrive' then clock_timestamp() else null end,case when p_action='arrive' then null else clock_timestamp() end)
  on conflict(ride_id,route_version,stop_index) do update set status=excluded.status,
    waiting_started_at=coalesce(ride_stop_lifecycle.waiting_started_at,excluded.waiting_started_at),ended_at=excluded.ended_at;
  progress_result := progress_result || private.stop_lifecycle_summary(p_ride_id,p_route_version);
  update public.ride_route_progress_operations set result=progress_result where ride_id=p_ride_id and operation_id=p_operation_id;
  return progress_result;
end;
$function$;
revoke all on function public.ride_api_v2_update_route_progress(uuid,uuid,integer,integer,text,uuid,text) from public,anon,authenticated;
grant execute on function public.ride_api_v2_update_route_progress(uuid,uuid,integer,integer,text,uuid,text) to service_role;

create function private.cancel_replaced_stop_lifecycle()
returns trigger language plpgsql security invoker set search_path='' as $function$
begin
  update public.ride_stop_lifecycle set status='cancelled',ended_at=clock_timestamp()
  where ride_id=new.id and route_version is distinct from new.active_route_version and status in ('planned','waiting');
  return new;
end;
$function$;
revoke all on function private.cancel_replaced_stop_lifecycle() from public,anon,authenticated;
grant execute on function private.cancel_replaced_stop_lifecycle() to service_role;
create trigger cancel_replaced_stop_lifecycle after update of active_route_version on public.rides for each row execute function private.cancel_replaced_stop_lifecycle();

create function private.broadcast_route_progress()
returns trigger language plpgsql security definer set search_path='' as $function$
begin
  perform private.send_to_active_ride_members(jsonb_build_object('rideId',new.ride_id),'route_progress_changed',new.ride_id);
  return new;
end;
$function$;
revoke all on function private.broadcast_route_progress() from public,anon,authenticated;
grant execute on function private.broadcast_route_progress() to service_role;
create trigger broadcast_route_progress after insert or update on public.ride_route_progress for each row execute function private.broadcast_route_progress();