create table public.ride_route_progress (
  ride_id uuid primary key references public.rides(id) on delete cascade,
  route_version integer not null check (route_version > 0),
  next_stop_index integer not null default 0
    check (next_stop_index between 0 and 8),
  status text not null default 'en_route'
    check (status in ('en_route', 'waiting')),
  updated_at timestamptz not null default now()
);

create table public.ride_waypoint_arrivals (
  ride_id uuid not null references public.rides(id) on delete cascade,
  route_version integer not null check (route_version > 0),
  stop_index integer not null check (stop_index between 0 and 7),
  member_id uuid not null references public.ride_members(id) on delete cascade,
  arrived_at timestamptz not null default now(),
  primary key (ride_id, route_version, stop_index, member_id)
);

create table public.ride_route_progress_operations (
  ride_id uuid not null references public.rides(id) on delete cascade,
  operation_id uuid not null,
  actor_user_id uuid not null,
  request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
  result jsonb not null,
  created_at timestamptz not null default now(),
  primary key (ride_id, operation_id)
);

alter table public.ride_route_progress enable row level security;
alter table public.ride_waypoint_arrivals enable row level security;
alter table public.ride_route_progress_operations enable row level security;

revoke all on public.ride_route_progress from public, anon, authenticated;
revoke all on public.ride_waypoint_arrivals from public, anon, authenticated;
revoke all on public.ride_route_progress_operations from public, anon, authenticated;

grant select, insert, update, delete on public.ride_route_progress to service_role;
grant select, insert, update, delete on public.ride_waypoint_arrivals to service_role;
grant select, insert, update, delete on public.ride_route_progress_operations to service_role;

insert into public.ride_route_progress (ride_id, route_version)
select id, active_route_version
from public.rides
where active_route_version is not null
on conflict (ride_id) do nothing;

create or replace function public.ride_api_v2_reset_route_progress()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  insert into public.ride_route_progress (
    ride_id, route_version, next_stop_index, status, updated_at
  ) values (
    new.ride_id, new.version, 0, 'en_route', now()
  ) on conflict (ride_id) do update
  set route_version = excluded.route_version,
      next_stop_index = 0,
      status = 'en_route',
      updated_at = excluded.updated_at;
  return new;
end
$function$;

create trigger ride_routes_reset_progress_after_insert
after insert on public.ride_routes
for each row execute function public.ride_api_v2_reset_route_progress();

create function public.ride_api_v2_get_route_progress(
  p_ride_id uuid,
  p_route_version integer
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  progress public.ride_route_progress;
  arrivals uuid[];
begin
  if p_route_version is null or p_route_version < 1 then
    return null;
  end if;

  select * into progress
  from public.ride_route_progress
  where ride_id = p_ride_id and route_version = p_route_version;

  if not found then
    return jsonb_build_object(
      'routeVersion', p_route_version,
      'nextStopIndex', 0,
      'status', 'en_route',
      'arrivedMemberIds', '[]'::jsonb
    );
  end if;

  select coalesce(array_agg(a.member_id order by a.arrived_at, a.member_id), '{}'::uuid[])
  into arrivals
  from public.ride_waypoint_arrivals as a
  join public.ride_members as m
    on m.id = a.member_id and m.ride_id = a.ride_id and m.left_at is null
  where a.ride_id = p_ride_id
    and a.route_version = p_route_version
    and a.stop_index = progress.next_stop_index;

  return jsonb_build_object(
    'routeVersion', progress.route_version,
    'nextStopIndex', progress.next_stop_index,
    'status', progress.status,
    'arrivedMemberIds', to_jsonb(arrivals)
  );
end
$function$;

create function public.ride_api_v2_update_route_progress(
  p_ride_id uuid,
  p_user_id uuid,
  p_route_version integer,
  p_stop_index integer,
  p_action text,
  p_operation_id uuid,
  p_request_hash text
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  ride public.rides;
  member public.ride_members;
  route public.ride_routes;
  progress public.ride_route_progress;
  existing public.ride_route_progress_operations;
  arrivals uuid[];
  stop_count integer;
  active_member_count integer;
  arrived_member_count integer;
  result jsonb;
begin
  select * into ride
  from public.rides
  where id = p_ride_id
  for update;

  if not found or ride.status = 'ended' then
    raise exception 'ride_not_found';
  end if;

  select * into member
  from public.ride_members
  where ride_id = p_ride_id and user_id = p_user_id and left_at is null;
  if not found then
    raise exception 'not_a_member';
  end if;

  if p_operation_id is null or p_request_hash is null
    or p_request_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_operation_id';
  end if;
  if p_action is null or p_action not in ('arrive', 'resume', 'skip') then
    raise exception 'invalid_route_progress_action';
  end if;

  select * into existing
  from public.ride_route_progress_operations
  where ride_id = p_ride_id and operation_id = p_operation_id;
  if found then
    if existing.actor_user_id is distinct from p_user_id
      or existing.request_hash is distinct from p_request_hash then
      raise exception 'operation_id_conflict';
    end if;
    return existing.result;
  end if;

  if ride.status <> 'active' then
    raise exception 'ride_not_active';
  end if;
  if ride.active_route_version is distinct from p_route_version then
    raise exception 'route_version_mismatch';
  end if;

  select * into route
  from public.ride_routes
  where ride_id = p_ride_id and version = p_route_version;
  if not found then
    raise exception 'route_required';
  end if;
  stop_count := jsonb_array_length(coalesce(route.waypoints, '[]'::jsonb));
  if p_stop_index is null or p_stop_index < 0 or p_stop_index >= stop_count then
    raise exception 'invalid_stop_index';
  end if;

  insert into public.ride_route_progress (
    ride_id, route_version, next_stop_index, status
  ) values (p_ride_id, p_route_version, 0, 'en_route')
  on conflict (ride_id) do nothing;

  select * into progress
  from public.ride_route_progress
  where ride_id = p_ride_id
  for update;

  if progress.route_version is distinct from p_route_version then
    raise exception 'route_version_mismatch';
  end if;
  if progress.next_stop_index is distinct from p_stop_index then
    raise exception 'stop_index_mismatch';
  end if;

  if p_action = 'arrive' then
    insert into public.ride_waypoint_arrivals (
      ride_id, route_version, stop_index, member_id
    ) values (p_ride_id, p_route_version, p_stop_index, member.id)
    on conflict do nothing;

    update public.ride_route_progress
    set status = 'waiting', updated_at = now()
    where ride_id = p_ride_id
    returning * into progress;
  else
    if member.role <> 'leader' or ride.leader_user_id is distinct from p_user_id then
      raise exception 'leader_only';
    end if;
    if p_action = 'resume' and progress.status <> 'waiting' then
      raise exception 'stop_not_waiting';
    end if;
    if p_action = 'resume' then
      select count(*) into active_member_count
      from public.ride_members
      where ride_id = p_ride_id and left_at is null;
      select count(distinct a.member_id) into arrived_member_count
      from public.ride_waypoint_arrivals as a
      join public.ride_members as m
        on m.id = a.member_id and m.ride_id = a.ride_id and m.left_at is null
      where a.ride_id = p_ride_id
        and a.route_version = p_route_version
        and a.stop_index = p_stop_index;
      if arrived_member_count < active_member_count then
        raise exception 'group_not_ready';
      end if;
    end if;

    update public.ride_route_progress
    set next_stop_index = next_stop_index + 1,
        status = 'en_route',
        updated_at = now()
    where ride_id = p_ride_id
    returning * into progress;
  end if;

  select coalesce(array_agg(a.member_id order by a.arrived_at, a.member_id), '{}'::uuid[])
  into arrivals
  from public.ride_waypoint_arrivals as a
  join public.ride_members as m
    on m.id = a.member_id and m.ride_id = a.ride_id and m.left_at is null
  where a.ride_id = p_ride_id
    and a.route_version = p_route_version
    and a.stop_index = progress.next_stop_index;

  result := jsonb_build_object(
    'routeVersion', progress.route_version,
    'nextStopIndex', progress.next_stop_index,
    'status', progress.status,
    'arrivedMemberIds', to_jsonb(arrivals)
  );
  insert into public.ride_route_progress_operations (
    ride_id, operation_id, actor_user_id, request_hash, result
  ) values (p_ride_id, p_operation_id, p_user_id, p_request_hash, result);

  return result;
end
$function$;

revoke all on function public.ride_api_v2_get_route_progress(uuid, integer)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_get_route_progress(uuid, integer)
  to service_role;

revoke all on function public.ride_api_v2_update_route_progress(
  uuid, uuid, integer, integer, text, uuid, text
) from public, anon, authenticated;
grant execute on function public.ride_api_v2_update_route_progress(
  uuid, uuid, integer, integer, text, uuid, text
) to service_role;