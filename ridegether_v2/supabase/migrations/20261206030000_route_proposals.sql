create table public.ride_route_proposals (
  id uuid primary key,
  ride_id uuid not null references public.rides(id) on delete cascade,
  proposer_member_id uuid not null references public.ride_members(id) on delete cascade,
  proposer_user_id uuid not null,
  proposer_name text not null,
  base_route_version integer not null check (base_route_version > 0),
  kind text not null check (kind in ('destination','along_route_stop')),
  place jsonb not null,
  status text not null default 'pending' check (status in ('pending','approved','rejected','expired','cancelled')),
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp()+interval '10 minutes',
  resolved_at timestamptz,
  resolution_reason text,
  applied_route_version integer,
  approval_request_hash text
);
create index ride_route_proposals_ride_status_idx on public.ride_route_proposals(ride_id,status,created_at desc);
alter table public.ride_route_proposals enable row level security;
revoke all on public.ride_route_proposals from public,anon,authenticated;
grant select,insert,update,delete on public.ride_route_proposals to service_role;

create function private.route_proposal_json(proposal public.ride_route_proposals)
returns jsonb language sql stable set search_path = '' as $function$
  select jsonb_build_object(
    'proposalId',proposal.id,'rideId',proposal.ride_id,
    'proposerMemberId',proposal.proposer_member_id,'proposerName',proposal.proposer_name,
    'baseRouteVersion',proposal.base_route_version,'kind',proposal.kind,'place',proposal.place,
    'status',proposal.status,'createdAt',proposal.created_at,'expiresAt',proposal.expires_at,
    'resolvedAt',proposal.resolved_at,'resolutionReason',proposal.resolution_reason,
    'appliedRouteVersion',proposal.applied_route_version
  );
$function$;
revoke all on function private.route_proposal_json(public.ride_route_proposals) from public,anon,authenticated;
grant execute on function private.route_proposal_json(public.ride_route_proposals) to service_role;

create function public.ride_api_v2_propose_route(
  p_ride_id uuid,p_user_id uuid,p_proposal_id uuid,p_expected_version integer,p_kind text,p_place jsonb
)
returns jsonb language plpgsql security invoker set search_path = '' as $function$
declare ride public.rides; member public.ride_members; proposal public.ride_route_proposals;
begin
  select * into ride from public.rides where id=p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  select * into member from public.ride_members where ride_id=p_ride_id and user_id=p_user_id and left_at is null;
  if not found then raise exception 'not_a_member'; end if;
  if ride.status<>'active' then raise exception 'ride_not_active'; end if;
  if p_proposal_id is null or p_kind is null or p_kind not in ('destination','along_route_stop') then raise exception 'invalid_proposal'; end if;
  if jsonb_typeof(p_place) is distinct from 'object' then raise exception 'invalid_proposal'; end if;
  if nullif(btrim(p_place->>'placeId'),'') is null or length(p_place->>'placeId')>256
    or nullif(btrim(p_place->>'name'),'') is null or length(p_place->>'name')>120
    or jsonb_typeof(p_place->'lat') is distinct from 'number'
    or jsonb_typeof(p_place->'lng') is distinct from 'number' then raise exception 'invalid_proposal'; end if;
  if not coalesce((p_place->>'lat')::double precision between -90 and 90,false)
    or not coalesce((p_place->>'lng')::double precision between -180 and 180,false)
    or exists(select 1 from jsonb_object_keys(p_place) key where key not in ('placeId','name','lat','lng')) then raise exception 'invalid_proposal'; end if;
  select * into proposal from public.ride_route_proposals where id=p_proposal_id;
  if found then
    if proposal.ride_id is distinct from p_ride_id or proposal.proposer_user_id is distinct from p_user_id
      or proposal.kind is distinct from p_kind or proposal.place is distinct from p_place
      or proposal.base_route_version is distinct from p_expected_version then raise exception 'operation_id_conflict'; end if;
    return private.route_proposal_json(proposal);
  end if;
  if p_expected_version is null or ride.active_route_version is distinct from p_expected_version then raise exception 'route_version_mismatch'; end if;
  insert into public.ride_route_proposals(id,ride_id,proposer_member_id,proposer_user_id,proposer_name,base_route_version,kind,place)
  values(p_proposal_id,p_ride_id,member.id,p_user_id,member.display_name,p_expected_version,p_kind,p_place)
  returning * into proposal;
  return private.route_proposal_json(proposal);
end;
$function$;

create function public.ride_api_v2_list_route_proposals(p_ride_id uuid,p_user_id uuid)
returns jsonb language plpgsql security invoker set search_path = '' as $function$
declare result jsonb;
begin
  if not exists(select 1 from public.ride_members where ride_id=p_ride_id and user_id=p_user_id and left_at is null) then raise exception 'not_a_member'; end if;
  update public.ride_route_proposals set status='expired',resolved_at=clock_timestamp(),resolution_reason='expired'
  where ride_id=p_ride_id and status='pending' and expires_at<=clock_timestamp();
  select coalesce(jsonb_agg(private.route_proposal_json(proposal) order by proposal.created_at desc),'[]'::jsonb) into result
  from (select * from public.ride_route_proposals where ride_id=p_ride_id order by created_at desc limit 20) proposal;
  return result;
end;
$function$;

create function public.ride_api_v2_resolve_route_proposal(p_ride_id uuid,p_user_id uuid,p_proposal_id uuid,p_action text)
returns jsonb language plpgsql security invoker set search_path = '' as $function$
declare ride public.rides; proposal public.ride_route_proposals; desired text;
begin
  select * into ride from public.rides where id=p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  if not exists(select 1 from public.ride_members where ride_id=p_ride_id and user_id=p_user_id and left_at is null) then raise exception 'not_a_member'; end if;
  select * into proposal from public.ride_route_proposals where id=p_proposal_id and ride_id=p_ride_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  if p_action='reject' then
    if ride.leader_user_id is distinct from p_user_id then raise exception 'leader_only'; end if;
    desired := 'rejected';
  elsif p_action='cancel' then
    if proposal.proposer_user_id is distinct from p_user_id then raise exception 'proposal_owner_only'; end if;
    desired := 'cancelled';
  else raise exception 'invalid_proposal_action'; end if;
  if proposal.status=desired then return private.route_proposal_json(proposal); end if;
  if proposal.status<>'pending' then raise exception 'proposal_not_pending'; end if;
  if proposal.expires_at<=clock_timestamp() then desired := 'expired'; end if;
  update public.ride_route_proposals set status=desired,resolved_at=clock_timestamp(),resolution_reason=p_action
  where id=p_proposal_id returning * into proposal;
  return private.route_proposal_json(proposal);
end;
$function$;

create function public.ride_api_v2_approve_route_proposal(
  p_ride_id uuid,p_user_id uuid,p_proposal_id uuid,p_request_hash text,p_route jsonb
)
returns jsonb language plpgsql security invoker set search_path = '' as $function$
declare ride public.rides; proposal public.ride_route_proposals; base public.ride_routes;
  selected public.ride_routes; next_stop integer; remaining jsonb; expected_stops jsonb; destination jsonb;
begin
  select * into ride from public.rides where id=p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  if ride.leader_user_id is distinct from p_user_id then raise exception 'leader_only'; end if;
  if not exists(select 1 from public.ride_members where ride_id=p_ride_id and user_id=p_user_id and role='leader' and left_at is null) then raise exception 'not_a_member'; end if;
  if ride.status<>'active' then raise exception 'ride_not_active'; end if;
  if p_request_hash is null or p_request_hash !~ '^[0-9a-f]{64}$' then raise exception 'invalid_operation_id'; end if;
  select * into proposal from public.ride_route_proposals where id=p_proposal_id and ride_id=p_ride_id for update;
  if not found then raise exception 'proposal_not_found'; end if;
  if proposal.status='approved' then
    if proposal.approval_request_hash is distinct from p_request_hash then raise exception 'operation_id_conflict'; end if;
    select * into selected from public.ride_routes where ride_id=p_ride_id and version=proposal.applied_route_version;
    return jsonb_build_object('proposal',private.route_proposal_json(proposal),'activeRoute',to_jsonb(selected));
  end if;
  if proposal.status<>'pending' then raise exception 'proposal_not_pending'; end if;
  if proposal.expires_at<=clock_timestamp() then
    update public.ride_route_proposals set status='expired',resolved_at=clock_timestamp(),resolution_reason='expired' where id=p_proposal_id returning * into proposal;
    return jsonb_build_object('error','proposal_expired','proposal',private.route_proposal_json(proposal));
  end if;
  if not exists(select 1 from public.ride_members where id=proposal.proposer_member_id and left_at is null) then raise exception 'proposal_not_pending'; end if;
  if ride.active_route_version is distinct from proposal.base_route_version then raise exception 'route_version_mismatch'; end if;
  select * into base from public.ride_routes where ride_id=p_ride_id and version=proposal.base_route_version;
  if not found then raise exception 'route_required'; end if;
  select coalesce(next_stop_index,0) into next_stop from public.ride_route_progress where ride_id=p_ride_id and route_version=proposal.base_route_version;
  select coalesce(jsonb_agg(value order by ordinal),'[]'::jsonb) into remaining
  from jsonb_array_elements(base.waypoints) with ordinality stop(value,ordinal) where ordinal>coalesce(next_stop,0);
  if proposal.kind='destination' then
    destination := proposal.place;
    expected_stops := remaining;
  else
    destination := jsonb_build_object('placeId',coalesce(base.destination_place_id,''),'name',base.destination_name,'lat',base.destination_lat,'lng',base.destination_lng);
    if jsonb_array_length(remaining)>=8 then raise exception 'invalid_waypoints'; end if;
    if exists(select 1 from jsonb_array_elements(remaining) value where value->>'placeId'=proposal.place->>'placeId') then raise exception 'invalid_waypoints'; end if;
    expected_stops := remaining || jsonb_build_array(proposal.place);
  end if;
  if jsonb_typeof(p_route) is distinct from 'object'
    or p_route->>'destinationPlaceId' is distinct from destination->>'placeId'
    or p_route->>'destinationName' is distinct from destination->>'name'
    or p_route->'destinationLat' is distinct from destination->'lat'
    or p_route->'destinationLng' is distinct from destination->'lng'
    or p_route->'waypoints' is distinct from expected_stops then raise exception 'proposal_payload_mismatch'; end if;
  update public.ride_route_proposals set status='approved',resolved_at=clock_timestamp(),approval_request_hash=p_request_hash where id=p_proposal_id;
  select * into selected from public.ride_api_v2_replace_active_route(p_ride_id,p_user_id,proposal.base_route_version,p_proposal_id,p_request_hash,p_route);
  update public.ride_route_proposals set applied_route_version=selected.version where id=p_proposal_id returning * into proposal;
  return jsonb_build_object('proposal',private.route_proposal_json(proposal),'activeRoute',to_jsonb(selected));
end;
$function$;

revoke all on function public.ride_api_v2_propose_route(uuid,uuid,uuid,integer,text,jsonb) from public,anon,authenticated;
revoke all on function public.ride_api_v2_list_route_proposals(uuid,uuid) from public,anon,authenticated;
revoke all on function public.ride_api_v2_resolve_route_proposal(uuid,uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.ride_api_v2_approve_route_proposal(uuid,uuid,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.ride_api_v2_propose_route(uuid,uuid,uuid,integer,text,jsonb) to service_role;
grant execute on function public.ride_api_v2_list_route_proposals(uuid,uuid) to service_role;
grant execute on function public.ride_api_v2_resolve_route_proposal(uuid,uuid,uuid,text) to service_role;
grant execute on function public.ride_api_v2_approve_route_proposal(uuid,uuid,uuid,text,jsonb) to service_role;

create function private.broadcast_route_proposal()
returns trigger language plpgsql security definer set search_path = '' as $function$
begin
  perform private.send_to_active_ride_members(jsonb_build_object('rideId',new.ride_id),'route_proposals_changed',new.ride_id);
  return new;
end;
$function$;
revoke all on function private.broadcast_route_proposal() from public,anon,authenticated;
grant execute on function private.broadcast_route_proposal() to service_role;
create trigger broadcast_route_proposal after insert or update on public.ride_route_proposals
for each row execute function private.broadcast_route_proposal();

create function private.invalidate_route_proposals()
returns trigger language plpgsql security definer set search_path = '' as $function$
begin
  update public.ride_route_proposals set status='cancelled',resolved_at=clock_timestamp(),resolution_reason='route_changed'
  where ride_id=new.id and status='pending' and base_route_version is distinct from new.active_route_version;
  return new;
end;
$function$;
revoke all on function private.invalidate_route_proposals() from public,anon,authenticated;
grant execute on function private.invalidate_route_proposals() to service_role;
create trigger invalidate_route_proposals after update of active_route_version on public.rides
for each row execute function private.invalidate_route_proposals();

create function private.cancel_departed_route_proposals()
returns trigger language plpgsql security definer set search_path = '' as $function$
begin
  if new.left_at is not null then
    update public.ride_route_proposals set status='cancelled',resolved_at=clock_timestamp(),resolution_reason='member_left'
    where proposer_member_id=new.id and status='pending';
  end if;
  return new;
end;
$function$;
revoke all on function private.cancel_departed_route_proposals() from public,anon,authenticated;
grant execute on function private.cancel_departed_route_proposals() to service_role;
create trigger cancel_departed_route_proposals after update of left_at on public.ride_members
for each row execute function private.cancel_departed_route_proposals();