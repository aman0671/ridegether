-- Additive upgrade reviewed against live schema; NEVER apply reconstructed baseline.
create table if not exists public.ride_routes (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  version integer not null check (version > 0),
  route_token text not null,
  encoded_polyline text not null,
  distance_m integer not null check (distance_m > 0),
  duration_s integer not null check (duration_s > 0),
  origin_place_id text,
  origin_name text not null,
  origin_lat double precision not null,
  origin_lng double precision not null,
  destination_place_id text,
  destination_name text not null,
  destination_lat double precision not null,
  destination_lng double precision not null,
  travel_mode text not null default 'DRIVE' check (travel_mode in ('DRIVE','TWO_WHEELER')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique (ride_id, version)
);

alter table public.ride_routes enable row level security;

alter table public.rides
  add column if not exists travel_mode text not null default 'DRIVE'
    check (travel_mode in ('DRIVE','TWO_WHEELER')),
  add column if not exists active_route_version integer;


-- Nullable coordinates preserve inserts from the existing browser API.
alter table public.rides
  add column if not exists origin_lat double precision,
  add column if not exists origin_lng double precision,
  add column if not exists destination_lat double precision,
  add column if not exists destination_lng double precision;

revoke all on public.ride_routes from anon, authenticated;
grant select, insert, update, delete on public.ride_routes to service_role;

-- These RPCs are server-only and SECURITY INVOKER. The authenticated edge
-- function supplies the verified user ID; public clients cannot execute them.
create or replace function public.ride_api_v2_create(p_user_id uuid, p_code text, p_input jsonb)
returns jsonb language plpgsql security invoker set search_path = '' as $fn$
declare r public.rides; m public.ride_members;
begin
  if p_user_id is null then raise exception 'unauthorized'; end if;
  insert into public.rides(code,name,leader_user_id,origin_place_id,origin_name,origin_lat,origin_lng,
    destination_place_id,destination_name,destination_lat,destination_lng,travel_mode,behind_threshold_m)
  values(p_code,p_input->>'name',p_user_id,p_input->>'originPlaceId',p_input->>'originName',
    (p_input->>'originLat')::float8,(p_input->>'originLng')::float8,
    p_input->>'destinationPlaceId',p_input->>'destinationName',
    (p_input->>'destinationLat')::float8,(p_input->>'destinationLng')::float8,
    p_input->>'travelMode',(p_input->>'behindThresholdM')::integer)
  returning * into r;
  insert into public.ride_members(ride_id,user_id,display_name,role)
  values(r.id,p_user_id,left(p_input->>'displayName',40),'leader') returning * into m;
  insert into public.ride_access(ride_id,user_id,member_id) values(r.id,p_user_id,m.id);
  return jsonb_build_object('ride',to_jsonb(r),'member',to_jsonb(m));
end $fn$;

create or replace function public.ride_api_v2_join(p_ride_id uuid, p_user_id uuid, p_display_name text)
returns setof public.ride_members language plpgsql security invoker set search_path = '' as $fn$
declare r public.rides; m public.ride_members;
begin
  if p_user_id is null then raise exception 'unauthorized'; end if;
  select * into r from public.rides where id=p_ride_id for update;
  if not found or r.status='ended' then raise exception 'ride_not_found'; end if;
  select * into m from public.ride_members where ride_id=p_ride_id and user_id=p_user_id order by joined_at limit 1;
  if found then
    update public.ride_members set left_at=null,display_name=left(p_display_name,40),
      role=case when r.leader_user_id=p_user_id then 'leader' else 'rider' end
    where id=m.id returning * into m;
  else
    insert into public.ride_members(ride_id,user_id,display_name,role)
    values(p_ride_id,p_user_id,left(p_display_name,40),case when r.leader_user_id=p_user_id then 'leader' else 'rider' end)
    returning * into m;
  end if;
  insert into public.ride_access(ride_id,user_id,member_id) values(p_ride_id,p_user_id,m.id)
    on conflict(ride_id,user_id) do update set member_id=excluded.member_id;
  return next m;
end $fn$;

create or replace function public.ride_api_v2_select_route(p_ride_id uuid,p_user_id uuid,
  p_route_token text,p_encoded_polyline text,p_distance_m integer,p_duration_s integer)
returns setof public.ride_routes language plpgsql security invoker set search_path = '' as $fn$
declare r public.rides; v integer; selected public.ride_routes;
begin
  select * into r from public.rides where id=p_ride_id for update;
  if not found or r.status='ended' then raise exception 'ride_not_found'; end if;
  if p_user_id is null or r.leader_user_id is distinct from p_user_id then raise exception 'leader_only'; end if;
  if r.status<>'waiting' then raise exception 'active_route_change_not_enabled'; end if;
  select coalesce(max(version),0)+1 into v from public.ride_routes where ride_id=p_ride_id;
  insert into public.ride_routes(ride_id,version,route_token,encoded_polyline,distance_m,duration_s,
    origin_place_id,origin_name,origin_lat,origin_lng,destination_place_id,destination_name,
    destination_lat,destination_lng,travel_mode,created_by)
  values(r.id,v,p_route_token,p_encoded_polyline,p_distance_m,p_duration_s,
    r.origin_place_id,r.origin_name,r.origin_lat,r.origin_lng,r.destination_place_id,r.destination_name,
    r.destination_lat,r.destination_lng,r.travel_mode,p_user_id) returning * into selected;
  update public.rides set active_route_version=v where id=p_ride_id;
  return next selected;
end $fn$;

create or replace function public.ride_api_v2_start_ride(p_ride_id uuid,p_user_id uuid)
returns setof public.rides language plpgsql security invoker set search_path = '' as $fn$
declare r public.rides;
begin
  select * into r from public.rides where id=p_ride_id for update;
  if not found or r.status='ended' then raise exception 'ride_not_found'; end if;
  if p_user_id is null or r.leader_user_id is distinct from p_user_id then raise exception 'leader_only'; end if;
  if r.active_route_version is null or not exists(select 1 from public.ride_routes where ride_id=r.id and version=r.active_route_version)
    then raise exception 'route_required'; end if;
  update public.rides set status='active',started_at=coalesce(started_at,now()) where id=r.id returning * into r;
  return next r;
end $fn$;

create or replace function public.ride_api_v2_end_ride(p_ride_id uuid,p_user_id uuid)
returns setof public.rides language plpgsql security invoker set search_path = '' as $fn$
declare r public.rides;
begin
  select * into r from public.rides where id=p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  if p_user_id is null or r.leader_user_id is distinct from p_user_id then raise exception 'leader_only'; end if;
  update public.rides set status='ended',ended_at=coalesce(ended_at,now()) where id=r.id returning * into r;
  delete from public.ride_events where ride_id=r.id and type='talk';
  delete from public.last_locations where ride_id=r.id;
  delete from public.ride_access where ride_id=r.id;
  update public.ride_members set left_at=coalesce(left_at,now()) where ride_id=r.id;
  return next r;
end $fn$;

create or replace function public.ride_api_v2_leave_ride(p_ride_id uuid,p_user_id uuid)
returns void language plpgsql security invoker set search_path = '' as $fn$
declare r public.rides; member_id_to_leave uuid;
begin
  select * into r from public.rides where id=p_ride_id for update;
  if not found or r.status='ended' then raise exception 'ride_not_found'; end if;
  if r.leader_user_id=p_user_id then raise exception 'leader_must_end'; end if;
  select member_id into member_id_to_leave from public.ride_access where ride_id=p_ride_id and user_id=p_user_id;
  if not found then raise exception 'not_a_member'; end if;
  delete from public.last_locations where ride_id=p_ride_id and member_id=member_id_to_leave;
  delete from public.ride_access where ride_id=p_ride_id and user_id=p_user_id;
  update public.ride_members set left_at=now() where id=member_id_to_leave;
end $fn$;

revoke all on function public.ride_api_v2_create(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.ride_api_v2_create(uuid,text,jsonb) to service_role;

revoke all on function public.ride_api_v2_join(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.ride_api_v2_join(uuid,uuid,text) to service_role;

revoke all on function public.ride_api_v2_select_route(uuid,uuid,text,text,integer,integer) from public,anon,authenticated;
grant execute on function public.ride_api_v2_select_route(uuid,uuid,text,text,integer,integer) to service_role;

revoke all on function public.ride_api_v2_start_ride(uuid,uuid) from public,anon,authenticated;
grant execute on function public.ride_api_v2_start_ride(uuid,uuid) to service_role;

revoke all on function public.ride_api_v2_end_ride(uuid,uuid) from public,anon,authenticated;
grant execute on function public.ride_api_v2_end_ride(uuid,uuid) to service_role;

revoke all on function public.ride_api_v2_leave_ride(uuid,uuid) from public,anon,authenticated;
grant execute on function public.ride_api_v2_leave_ride(uuid,uuid) to service_role;


-- Play compliance: preserve leave/rejoin membership, delete ended ride data,
-- and queue Auth/Storage cleanup for the sole ride-api-v2 Edge Function.

create schema if not exists private;

create table if not exists private.pending_identity_cleanup (
  user_id uuid primary key,
  avatar_path text,
  delete_linked_account boolean not null default false,
  source_ride_id uuid,
  requested_at timestamptz not null default now(),
  attempts integer not null default 0,
  last_error text
);

alter table private.pending_identity_cleanup enable row level security;
revoke all on private.pending_identity_cleanup from public, anon, authenticated;
grant select, insert, update, delete on private.pending_identity_cleanup
  to service_role;

-- Keep clean database resets aligned with the production deployment bundle.
-- Rejoining reactivates the unique (ride_id, user_id) row rather than creating
-- a duplicate, so active-ride history remains attached to the same member id.
create or replace function public.ride_api_v2_join(
  p_ride_id uuid,
  p_user_id uuid,
  p_display_name text
)
returns setof public.ride_members
language plpgsql
security invoker
set search_path = ''
as $fn$
declare
  r public.rides;
  m public.ride_members;
begin
  if p_user_id is null then
    raise exception 'unauthorized';
  end if;

  select * into r
  from public.rides
  where id = p_ride_id
  for update;

  if not found or r.status = 'ended' then
    raise exception 'ride_not_found';
  end if;

  select * into m
  from public.ride_members
  where ride_id = p_ride_id and user_id = p_user_id
  order by joined_at
  limit 1;

  if found then
    update public.ride_members
    set
      left_at = null,
      display_name = left(p_display_name, 40),
      role = case
        when r.leader_user_id = p_user_id then 'leader'
        else 'rider'
      end
    where id = m.id
    returning * into m;
  else
    insert into public.ride_members (
      ride_id,
      user_id,
      display_name,
      role
    )
    values (
      p_ride_id,
      p_user_id,
      left(p_display_name, 40),
      case when r.leader_user_id = p_user_id then 'leader' else 'rider' end
    )
    returning * into m;
  end if;

  insert into public.ride_access (ride_id, user_id, member_id)
  values (p_ride_id, p_user_id, m.id)
  on conflict (ride_id, user_id) do update
  set member_id = excluded.member_id;

  return next m;
end;
$fn$;

create or replace function public.ride_api_v2_leave_ride(
  p_ride_id uuid,
  p_user_id uuid
)
returns void
language plpgsql
security invoker
set search_path = ''
as $fn$
declare
  r public.rides;
  member_id_to_leave uuid;
begin
  select * into r
  from public.rides
  where id = p_ride_id
  for update;

  if not found or r.status = 'ended' then
    raise exception 'ride_not_found';
  end if;
  if r.leader_user_id = p_user_id then
    raise exception 'leader_must_end';
  end if;

  select member_id into member_id_to_leave
  from public.ride_access
  where ride_id = p_ride_id and user_id = p_user_id;

  if not found then
    raise exception 'not_a_member';
  end if;

  delete from public.last_locations
  where ride_id = p_ride_id and member_id = member_id_to_leave;

  delete from public.ride_access
  where ride_id = p_ride_id and user_id = p_user_id;

  update public.ride_members
  set left_at = now()
  where id = member_id_to_leave;
end;
$fn$;

-- The return type changes from SETOF rides to JSON so the Edge Function can
-- receive the captured ended ride plus the identities it should classify.
drop function if exists public.ride_api_v2_end_ride(uuid, uuid);

create function public.ride_api_v2_end_ride(
  p_ride_id uuid,
  p_user_id uuid
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $fn$
declare
  r public.rides;
  cleanup_user_ids uuid[];
begin
  select * into r
  from public.rides
  where id = p_ride_id
  for update;

  if not found then
    raise exception 'ride_not_found';
  end if;
  if p_user_id is null or r.leader_user_id is distinct from p_user_id then
    raise exception 'leader_only';
  end if;

  r.status := 'ended';
  r.ended_at := coalesce(r.ended_at, now());

  select coalesce(array_agg(distinct user_id), array[]::uuid[])
  into cleanup_user_ids
  from public.ride_members
  where ride_id = r.id;

  insert into private.pending_identity_cleanup as pending (
    user_id,
    avatar_path,
    delete_linked_account,
    source_ride_id
  )
  select
    member.user_id,
    max(member.avatar_path),
    false,
    r.id
  from public.ride_members as member
  where member.ride_id = r.id
  group by member.user_id
  on conflict (user_id) do update
  set
    avatar_path = coalesce(excluded.avatar_path, pending.avatar_path),
    delete_linked_account = pending.delete_linked_account
      or excluded.delete_linked_account,
    source_ride_id = excluded.source_ride_id,
    requested_at = least(pending.requested_at, excluded.requested_at),
    last_error = null;

  delete from private.sos_route_summary_cache
  where event_id in (
      select id from public.ride_events where ride_id = r.id
    )
    or member_id in (
      select id from public.ride_members where ride_id = r.id
    );

  delete from private.rate_limit_counters
  where scope_id = r.id::text;

  delete from public.rides
  where id = r.id;

  return jsonb_build_object(
    'ride', to_jsonb(r),
    'cleanupUserIds', to_jsonb(cleanup_user_ids)
  );
end;
$fn$;

create or replace function public.ride_api_v2_prepare_account_deletion(
  p_user_id uuid,
  p_end_led_rides boolean
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $fn$
declare
  led_ride record;
  captured_avatar_path text;
  led_cleanup_user_ids uuid[];
  cleanup_user_ids uuid[] := array[p_user_id];
begin
  if p_user_id is null then
    raise exception 'unauthorized';
  end if;

  if coalesce(p_end_led_rides, false) = false and exists (
    select 1
    from public.rides
    where leader_user_id = p_user_id and status <> 'ended'
  ) then
    raise exception 'leader_must_end_before_account_delete';
  end if;

  select max(avatar_path)
  into captured_avatar_path
  from public.ride_members
  where user_id = p_user_id;

  for led_ride in
    select id
    from public.rides
    where leader_user_id = p_user_id
    order by created_at
  loop
    select coalesce(array_agg(distinct member.user_id), array[]::uuid[])
    into led_cleanup_user_ids
    from public.ride_members as member
    where member.ride_id = led_ride.id;

    cleanup_user_ids := cleanup_user_ids || led_cleanup_user_ids;

    perform public.ride_api_v2_end_ride(led_ride.id, p_user_id);
  end loop;

  cleanup_user_ids := array(
    select distinct user_id
    from unnest(cleanup_user_ids) as t(user_id)
    order by user_id
  );

  delete from public.ride_members
  where user_id = p_user_id;

  delete from public.user_entitlements
  where user_id = p_user_id;

  insert into private.pending_identity_cleanup as pending (
    user_id,
    avatar_path,
    delete_linked_account,
    source_ride_id
  )
  values (p_user_id, captured_avatar_path, true, null)
  on conflict (user_id) do update
  set
    avatar_path = coalesce(excluded.avatar_path, pending.avatar_path),
    delete_linked_account = true,
    requested_at = least(pending.requested_at, excluded.requested_at),
    last_error = null;

  return jsonb_build_object(
    'status', 'prepared',
    'cleanupUserIds', to_jsonb(cleanup_user_ids)
  );
end;
$fn$;

create or replace function public.ride_api_v2_has_active_membership(p_user_id uuid)
returns boolean
language sql
security invoker
stable
set search_path = ''
as $fn$
  select exists (
    select 1
    from public.ride_members as member
    join public.rides as ride on ride.id = member.ride_id
    where member.user_id = p_user_id
      and ride.status <> 'ended'
  );
$fn$;

create or replace function public.ride_api_v2_finish_identity_cleanup(p_user_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $fn$
begin
  delete from private.pending_identity_cleanup
  where user_id = p_user_id;
end;
$fn$;

-- The private schema is intentionally not exposed through PostgREST. These
-- service-only RPCs give ride-api-v2 the minimum queue surface it needs.
create or replace function public.ride_api_v2_get_pending_identity_cleanup(
  p_user_ids uuid[]
)
returns table (
  user_id uuid,
  avatar_path text,
  delete_linked_account boolean
)
language sql
security invoker
stable
set search_path = ''
as $fn$
  select
    pending.user_id,
    pending.avatar_path,
    pending.delete_linked_account
  from private.pending_identity_cleanup as pending
  where pending.user_id = any(coalesce(p_user_ids, array[]::uuid[]))
  order by pending.user_id;
$fn$;

create or replace function public.ride_api_v2_record_identity_cleanup_failure(
  p_user_id uuid,
  p_error_class text
)
returns void
language plpgsql
security invoker
set search_path = ''
as $fn$
begin
  if p_user_id is null then
    raise exception 'unauthorized';
  end if;

  update private.pending_identity_cleanup
  set
    attempts = attempts + 1,
    last_error = left(
      coalesce(nullif(trim(p_error_class), ''), 'UnknownError'),
      80
    )
  where user_id = p_user_id;
end;
$fn$;

revoke all on function public.ride_api_v2_join(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_join(uuid, uuid, text)
  to service_role;

revoke all on function public.ride_api_v2_leave_ride(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_leave_ride(uuid, uuid)
  to service_role;

revoke all on function public.ride_api_v2_end_ride(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_end_ride(uuid, uuid)
  to service_role;

revoke all on function public.ride_api_v2_prepare_account_deletion(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_prepare_account_deletion(uuid, boolean)
  to service_role;

revoke all on function public.ride_api_v2_has_active_membership(uuid)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_has_active_membership(uuid)
  to service_role;

revoke all on function public.ride_api_v2_finish_identity_cleanup(uuid)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_finish_identity_cleanup(uuid)
  to service_role;

revoke all on function public.ride_api_v2_get_pending_identity_cleanup(uuid[])
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_get_pending_identity_cleanup(uuid[])
  to service_role;

revoke all on function public.ride_api_v2_record_identity_cleanup_failure(uuid, text)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_record_identity_cleanup_failure(uuid, text)
  to service_role;
