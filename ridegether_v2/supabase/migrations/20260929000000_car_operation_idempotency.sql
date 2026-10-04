-- Durable client-operation idempotency for ride-api-v2 Create requests.
-- Operation rows are intentionally independent of rides so an ended ride can
-- never turn a replay into a second Create operation.

create schema if not exists private;

create table if not exists private.ride_client_operations (
  user_id uuid not null references auth.users(id) on delete cascade,
  operation_id uuid not null,
  operation_type text not null check (operation_type = 'create'),
  request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
  status text not null check (status in ('pending', 'succeeded', 'failed')),
  result_ride_id uuid,
  result_member_id uuid,
  error_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '30 days'),
  primary key (user_id, operation_id)
);

alter table private.ride_client_operations enable row level security;
revoke all on private.ride_client_operations from public, anon, authenticated;
grant select, insert, update, delete on private.ride_client_operations
  to service_role;

drop function if exists public.ride_api_v2_create(uuid, text, jsonb);

create or replace function public.ride_api_v2_create(
  p_user_id uuid,
  p_code text,
  p_operation_id uuid,
  p_request_hash text,
  p_input jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $fn$
declare
  operation_row private.ride_client_operations;
  inserted_count integer;
  r public.rides;
  m public.ride_members;
begin
  if p_user_id is null then
    raise exception 'unauthorized';
  end if;
  if p_operation_id is null
      or p_request_hash is null
      or p_request_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_operation_id';
  end if;

  delete from private.ride_client_operations
  where user_id = p_user_id and expires_at <= now();

  insert into private.ride_client_operations (
    user_id,
    operation_id,
    operation_type,
    request_hash,
    status
  ) values (
    p_user_id,
    p_operation_id,
    'create',
    p_request_hash,
    'pending'
  )
  on conflict (user_id, operation_id) do nothing;
  get diagnostics inserted_count = row_count;

  select * into operation_row
  from private.ride_client_operations
  where user_id = p_user_id and operation_id = p_operation_id
  for update;

  if operation_row.request_hash is distinct from p_request_hash
      or operation_row.operation_type <> 'create' then
    raise exception 'operation_id_conflict';
  end if;

  if inserted_count = 0 then
    if operation_row.status = 'succeeded' then
      select * into r
      from public.rides
      where id = operation_row.result_ride_id;

      select * into m
      from public.ride_members
      where id = operation_row.result_member_id;

      return jsonb_build_object(
        'operationId', operation_row.operation_id,
        'status', operation_row.status,
        'rideId', operation_row.result_ride_id,
        'memberId', operation_row.result_member_id,
        'resultAvailable', r.id is not null and m.id is not null,
        'ride', case when r.id is null then null else to_jsonb(r) end,
        'member', case when m.id is null then null else to_jsonb(m) end
      );
    end if;
    if operation_row.status = 'failed' then
      raise exception '%', coalesce(operation_row.error_code, 'operation_failed');
    end if;
    raise exception 'operation_in_progress';
  end if;

  insert into public.rides (
    code,
    name,
    leader_user_id,
    origin_place_id,
    origin_name,
    origin_lat,
    origin_lng,
    destination_place_id,
    destination_name,
    destination_lat,
    destination_lng,
    travel_mode,
    behind_threshold_m
  ) values (
    p_code,
    p_input->>'name',
    p_user_id,
    p_input->>'originPlaceId',
    p_input->>'originName',
    (p_input->>'originLat')::double precision,
    (p_input->>'originLng')::double precision,
    p_input->>'destinationPlaceId',
    p_input->>'destinationName',
    (p_input->>'destinationLat')::double precision,
    (p_input->>'destinationLng')::double precision,
    p_input->>'travelMode',
    (p_input->>'behindThresholdM')::integer
  )
  returning * into r;

  insert into public.ride_members (ride_id, user_id, display_name, role)
  values (r.id, p_user_id, left(p_input->>'displayName', 40), 'leader')
  returning * into m;

  insert into public.ride_access (ride_id, user_id, member_id)
  values (r.id, p_user_id, m.id);

  update private.ride_client_operations
  set
    status = 'succeeded',
    result_ride_id = r.id,
    result_member_id = m.id,
    updated_at = now()
  where user_id = p_user_id and operation_id = p_operation_id;

  return jsonb_build_object(
    'operationId', p_operation_id,
    'status', 'succeeded',
    'rideId', r.id,
    'memberId', m.id,
    'resultAvailable', true,
    'ride', to_jsonb(r),
    'member', to_jsonb(m)
  );
end;
$fn$;

create or replace function public.ride_api_v2_get_create_operation(
  p_user_id uuid,
  p_operation_id uuid
)
returns jsonb
language plpgsql
security invoker
stable
set search_path = ''
as $fn$
declare
  operation_row private.ride_client_operations;
  r public.rides;
  m public.ride_members;
begin
  if p_user_id is null or p_operation_id is null then
    return null;
  end if;

  select * into operation_row
  from private.ride_client_operations
  where user_id = p_user_id
    and operation_id = p_operation_id
    and operation_type = 'create'
    and expires_at > now();

  if not found then
    return null;
  end if;

  select * into r from public.rides where id = operation_row.result_ride_id;
  select * into m
  from public.ride_members
  where id = operation_row.result_member_id;

  return jsonb_build_object(
    'operationId', operation_row.operation_id,
    'status', operation_row.status,
    'rideId', operation_row.result_ride_id,
    'memberId', operation_row.result_member_id,
    'resultAvailable', r.id is not null and m.id is not null,
    'ride', case when r.id is null then null else to_jsonb(r) end,
    'member', case when m.id is null then null else to_jsonb(m) end
  );
end;
$fn$;

create or replace function private.delete_expired_ride_client_operations()
returns bigint
language plpgsql
security invoker
set search_path = ''
as $fn$
declare
  deleted_count bigint;
begin
  delete from private.ride_client_operations where expires_at <= now();
  get diagnostics deleted_count = row_count;
  return deleted_count;
end;
$fn$;

create or replace function private.clear_deleted_account_operations()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $fn$
begin
  if new.delete_linked_account then
    delete from private.ride_client_operations where user_id = new.user_id;
  end if;
  return new;
end;
$fn$;

drop trigger if exists pending_cleanup_clear_client_operations
  on private.pending_identity_cleanup;
create trigger pending_cleanup_clear_client_operations
after insert or update of delete_linked_account
on private.pending_identity_cleanup
for each row execute function private.clear_deleted_account_operations();

revoke all on function public.ride_api_v2_create(uuid, text, uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_create(uuid, text, uuid, text, jsonb)
  to service_role;

revoke all on function public.ride_api_v2_get_create_operation(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_get_create_operation(uuid, uuid)
  to service_role;

revoke all on function private.delete_expired_ride_client_operations()
  from public, anon, authenticated;
grant execute on function private.delete_expired_ride_client_operations()
  to service_role;

revoke all on function private.clear_deleted_account_operations()
  from public, anon, authenticated;
