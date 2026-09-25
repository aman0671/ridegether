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
