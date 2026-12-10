create function public.ride_api_v2_propose_route_with_stop_plan(
  p_ride_id uuid,
  p_user_id uuid,
  p_proposal_id uuid,
  p_expected_version integer,
  p_kind text,
  p_place jsonb,
  p_stop_plan jsonb
)
returns jsonb language plpgsql security invoker set search_path = '' as $function$
declare
  ride public.rides;
  member public.ride_members;
  proposal public.ride_route_proposals;
  result jsonb;
begin
  if p_kind = 'destination' then
    if p_stop_plan is not null then raise exception 'invalid_proposal'; end if;
  elsif p_kind = 'along_route_stop' then
    if jsonb_typeof(p_stop_plan) is distinct from 'object'
      or exists(select 1 from jsonb_object_keys(p_stop_plan) key where key not in ('category','dwellS','notes'))
      or (select count(*) from jsonb_object_keys(p_stop_plan)) <> 3 then
      raise exception 'invalid_proposal';
    end if;
    if jsonb_typeof(p_stop_plan->'category') is distinct from 'string'
      or p_stop_plan->>'category' not in ('fuel','food','rest','meetup','sightseeing','other')
      or jsonb_typeof(p_stop_plan->'dwellS') is distinct from 'number'
      or jsonb_typeof(p_stop_plan->'notes') is distinct from 'string' then
      raise exception 'invalid_proposal';
    end if;
    if (p_stop_plan->>'dwellS')::numeric < 0
      or (p_stop_plan->>'dwellS')::numeric > 7200
      or (p_stop_plan->>'dwellS')::numeric <> floor((p_stop_plan->>'dwellS')::numeric)
      or length(p_stop_plan->>'notes') > 160 then
      raise exception 'invalid_proposal';
    end if;
  else
    raise exception 'invalid_proposal';
  end if;

  select * into ride from public.rides where id = p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  select * into member from public.ride_members
    where ride_id = p_ride_id and user_id = p_user_id and left_at is null;
  if not found then raise exception 'not_a_member'; end if;
  if ride.status <> 'active' then raise exception 'ride_not_active'; end if;

  select * into proposal from public.ride_route_proposals where id = p_proposal_id for update;
  if found then
    if proposal.ride_id is distinct from p_ride_id
      or proposal.proposer_user_id is distinct from p_user_id
      or proposal.kind is distinct from p_kind
      or proposal.base_route_version is distinct from p_expected_version
      or (proposal.place - 'category' - 'dwellS' - 'notes') is distinct from p_place
      or (p_kind = 'along_route_stop' and (
        coalesce(proposal.place->>'category','other') is distinct from p_stop_plan->>'category'
        or coalesce((proposal.place->>'dwellS')::integer,0) is distinct from (p_stop_plan->>'dwellS')::integer
        or coalesce(proposal.place->>'notes','') is distinct from p_stop_plan->>'notes'
      )) then
      raise exception 'operation_id_conflict';
    end if;
    return private.route_proposal_json(proposal);
  end if;

  result := public.ride_api_v2_propose_route(
    p_ride_id,p_user_id,p_proposal_id,p_expected_version,p_kind,p_place
  );
  if p_stop_plan is null then return result; end if;

  update public.ride_route_proposals
    set place = place || p_stop_plan
    where id = p_proposal_id
    returning * into proposal;
  return private.route_proposal_json(proposal);
end;
$function$;
revoke all on function public.ride_api_v2_propose_route_with_stop_plan(uuid,uuid,uuid,integer,text,jsonb,jsonb)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_propose_route_with_stop_plan(uuid,uuid,uuid,integer,text,jsonb,jsonb)
  to service_role;