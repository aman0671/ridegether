-- Typed idempotency and atomic prepared-route creation for phone-to-car handoff.
-- The private operation journal remains independent of rides so recovery and
-- replay protection survive ride deletion for the configured retention period.

alter table private.ride_client_operations
  drop constraint if exists ride_client_operations_operation_type_check;

alter table private.ride_client_operations
  add constraint ride_client_operations_operation_type_check
  check (operation_type in ('create', 'join', 'start'));

create or replace function public.ride_api_v2_start_ride(
  p_ride_id uuid,
  p_user_id uuid
)
returns setof public.rides
language plpgsql
security invoker
set search_path = ''
as $fn$
declare
  r public.rides;
begin
  select * into r
  from public.rides
  where id = p_ride_id
  for update;

  if not found or r.status = 'ended' then
    raise exception 'ride_not_found';
  end if;
  if p_user_id is null or r.leader_user_id is distinct from p_user_id then
    raise exception 'leader_only';
  end if;
  if r.active_route_version is null or not exists (
    select 1 from public.ride_routes
    where ride_id = r.id and version = r.active_route_version
  ) then
    raise exception 'route_required';
  end if;

  if r.status = 'waiting' then
    update public.rides
    set status = 'active', started_at = coalesce(started_at, now())
    where id = r.id and status = 'waiting'
    returning * into r;
  end if;

  return next r;
end;
$fn$;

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
  selected public.ride_routes;
  selected_input jsonb;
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
    user_id, operation_id, operation_type, request_hash, status
  ) values (
    p_user_id, p_operation_id, 'create', p_request_hash, 'pending'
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
      select * into r from public.rides
      where id = operation_row.result_ride_id;
      select * into m from public.ride_members
      where id = operation_row.result_member_id;
      if r.id is not null and r.active_route_version is not null then
        select * into selected from public.ride_routes
        where ride_id = r.id and version = r.active_route_version;
      end if;
      return jsonb_build_object(
        'operationId', operation_row.operation_id,
        'status', operation_row.status,
        'rideId', operation_row.result_ride_id,
        'memberId', operation_row.result_member_id,
        'resultAvailable', r.id is not null and m.id is not null,
        'ride', case when r.id is null then null else to_jsonb(r) end,
        'member', case when m.id is null then null else to_jsonb(m) end,
        'activeRoute', case when selected.id is null then null else to_jsonb(selected) end
      );
    end if;
    if operation_row.status = 'failed' then
      raise exception '%', coalesce(operation_row.error_code, 'operation_failed');
    end if;
    raise exception 'operation_in_progress';
  end if;

  insert into public.rides (
    code, name, leader_user_id,
    origin_place_id, origin_name, origin_lat, origin_lng,
    destination_place_id, destination_name, destination_lat, destination_lng,
    travel_mode, behind_threshold_m
  ) values (
    p_code, p_input->>'name', p_user_id,
    p_input->>'originPlaceId', p_input->>'originName',
    (p_input->>'originLat')::double precision,
    (p_input->>'originLng')::double precision,
    p_input->>'destinationPlaceId', p_input->>'destinationName',
    (p_input->>'destinationLat')::double precision,
    (p_input->>'destinationLng')::double precision,
    p_input->>'travelMode', (p_input->>'behindThresholdM')::integer
  )
  returning * into r;

  insert into public.ride_members (ride_id, user_id, display_name, role)
  values (r.id, p_user_id, left(p_input->>'displayName', 40), 'leader')
  returning * into m;

  insert into public.ride_access (ride_id, user_id, member_id)
  values (r.id, p_user_id, m.id);

  selected_input := p_input->'selectedRoute';
  if selected_input is not null and selected_input <> 'null'::jsonb then
    insert into public.ride_routes (
      ride_id, version, route_token, encoded_polyline, distance_m, duration_s,
      origin_place_id, origin_name, origin_lat, origin_lng,
      destination_place_id, destination_name, destination_lat, destination_lng,
      travel_mode, created_by
    ) values (
      r.id, 1, selected_input->>'routeToken',
      selected_input->>'encodedPolyline',
      (selected_input->>'distanceM')::integer,
      (selected_input->>'durationS')::integer,
      r.origin_place_id, r.origin_name, r.origin_lat, r.origin_lng,
      r.destination_place_id, r.destination_name,
      r.destination_lat, r.destination_lng, r.travel_mode, p_user_id
    )
    returning * into selected;

    update public.rides set active_route_version = 1
    where id = r.id
    returning * into r;
  end if;

  update private.ride_client_operations
  set status = 'succeeded', result_ride_id = r.id,
      result_member_id = m.id, updated_at = now()
  where user_id = p_user_id and operation_id = p_operation_id;

  return jsonb_build_object(
    'operationId', p_operation_id,
    'status', 'succeeded',
    'rideId', r.id,
    'memberId', m.id,
    'resultAvailable', true,
    'ride', to_jsonb(r),
    'member', to_jsonb(m),
    'activeRoute', case when selected.id is null then null else to_jsonb(selected) end
  );
end;
$fn$;

create or replace function public.ride_api_v2_get_client_operation(
  p_user_id uuid,
  p_operation_id uuid,
  p_operation_type text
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
  selected public.ride_routes;
begin
  if p_user_id is null or p_operation_id is null
      or p_operation_type not in ('create', 'join', 'start') then
    return null;
  end if;

  select * into operation_row
  from private.ride_client_operations
  where user_id = p_user_id
    and operation_id = p_operation_id
    and operation_type = p_operation_type
    and expires_at > now();
  if not found then return null; end if;

  select * into r from public.rides where id = operation_row.result_ride_id;
  select * into m from public.ride_members
  where id = operation_row.result_member_id;
  if r.id is not null and r.active_route_version is not null then
    select * into selected from public.ride_routes
    where ride_id = r.id and version = r.active_route_version;
  end if;

  return jsonb_build_object(
    'operationId', operation_row.operation_id,
    'operationType', operation_row.operation_type,
    'requestHash', operation_row.request_hash,
    'status', operation_row.status,
    'rideId', operation_row.result_ride_id,
    'memberId', operation_row.result_member_id,
    'errorCode', operation_row.error_code,
    'resultAvailable', r.id is not null,
    'ride', case when r.id is null then null else to_jsonb(r) end,
    'member', case when m.id is null then null else to_jsonb(m) end,
    'activeRoute', case when selected.id is null then null else to_jsonb(selected) end
  );
end;
$fn$;

create or replace function public.ride_api_v2_get_create_operation(
  p_user_id uuid,
  p_operation_id uuid
)
returns jsonb
language sql
security invoker
stable
set search_path = ''
as $fn$
  select public.ride_api_v2_get_client_operation(
    p_user_id, p_operation_id, 'create'
  );
$fn$;

create or replace function public.ride_api_v2_join_operation(
  p_user_id uuid,
  p_operation_id uuid,
  p_request_hash text,
  p_code text,
  p_display_name text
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
  if p_user_id is null then raise exception 'unauthorized'; end if;
  if p_operation_id is null or p_request_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_operation_id';
  end if;

  delete from private.ride_client_operations
  where user_id = p_user_id and expires_at <= now();
  insert into private.ride_client_operations (
    user_id, operation_id, operation_type, request_hash, status
  ) values (p_user_id, p_operation_id, 'join', p_request_hash, 'pending')
  on conflict (user_id, operation_id) do nothing;
  get diagnostics inserted_count = row_count;

  select * into operation_row from private.ride_client_operations
  where user_id = p_user_id and operation_id = p_operation_id
  for update;
  if operation_row.request_hash is distinct from p_request_hash
      or operation_row.operation_type <> 'join' then
    raise exception 'operation_id_conflict';
  end if;
  if inserted_count = 0 then
    if operation_row.status = 'succeeded' then
      select * into r from public.rides where id = operation_row.result_ride_id;
      select * into m from public.ride_members where id = operation_row.result_member_id;
      return jsonb_build_object(
        'operationId', operation_row.operation_id,
        'operationType', 'join',
        'status', operation_row.status,
        'rideId', operation_row.result_ride_id,
        'memberId', operation_row.result_member_id,
        'ride', case when r.id is null then null else to_jsonb(r) end,
        'member', case when m.id is null then null else to_jsonb(m) end
      );
    end if;
    if operation_row.status = 'failed' then
      raise exception '%', coalesce(operation_row.error_code, 'operation_failed');
    end if;
    raise exception 'operation_in_progress';
  end if;

  select * into r from public.rides
  where code = p_code and status <> 'ended'
  for update;
  if not found then raise exception 'ride_not_found'; end if;

  select * into m
  from public.ride_api_v2_join(r.id, p_user_id, p_display_name);

  update private.ride_client_operations
  set status = 'succeeded', result_ride_id = r.id,
      result_member_id = m.id, updated_at = now()
  where user_id = p_user_id and operation_id = p_operation_id;

  return jsonb_build_object(
    'operationId', p_operation_id,
    'operationType', 'join',
    'status', 'succeeded',
    'rideId', r.id,
    'memberId', m.id,
    'ride', to_jsonb(r),
    'member', to_jsonb(m)
  );
end;
$fn$;

create or replace function public.ride_api_v2_start_ride_operation(
  p_user_id uuid,
  p_operation_id uuid,
  p_request_hash text,
  p_ride_id uuid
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
  if p_user_id is null then raise exception 'unauthorized'; end if;
  if p_operation_id is null or p_request_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_operation_id';
  end if;

  delete from private.ride_client_operations
  where user_id = p_user_id and expires_at <= now();
  insert into private.ride_client_operations (
    user_id, operation_id, operation_type, request_hash, status
  ) values (p_user_id, p_operation_id, 'start', p_request_hash, 'pending')
  on conflict (user_id, operation_id) do nothing;
  get diagnostics inserted_count = row_count;

  select * into operation_row from private.ride_client_operations
  where user_id = p_user_id and operation_id = p_operation_id
  for update;
  if operation_row.request_hash is distinct from p_request_hash
      or operation_row.operation_type <> 'start' then
    raise exception 'operation_id_conflict';
  end if;
  if inserted_count = 0 then
    if operation_row.status = 'succeeded' then
      select * into r from public.rides where id = operation_row.result_ride_id;
      return jsonb_build_object(
        'operationId', operation_row.operation_id,
        'operationType', 'start',
        'status', operation_row.status,
        'rideId', operation_row.result_ride_id,
        'memberId', operation_row.result_member_id,
        'ride', case when r.id is null then null else to_jsonb(r) end
      );
    end if;
    if operation_row.status = 'failed' then
      raise exception '%', coalesce(operation_row.error_code, 'operation_failed');
    end if;
    raise exception 'operation_in_progress';
  end if;

  select * into r from public.ride_api_v2_start_ride(p_ride_id, p_user_id);
  select * into m from public.ride_members
  where ride_id = r.id and user_id = p_user_id
  order by joined_at limit 1;

  update private.ride_client_operations
  set status = 'succeeded', result_ride_id = r.id,
      result_member_id = m.id, updated_at = now()
  where user_id = p_user_id and operation_id = p_operation_id;

  return jsonb_build_object(
    'operationId', p_operation_id,
    'operationType', 'start',
    'status', 'succeeded',
    'rideId', r.id,
    'memberId', m.id,
    'ride', to_jsonb(r)
  );
end;
$fn$;

revoke all on function public.ride_api_v2_start_ride(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_start_ride(uuid, uuid)
  to service_role;

revoke all on function public.ride_api_v2_get_client_operation(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_get_client_operation(uuid, uuid, text)
  to service_role;

revoke all on function public.ride_api_v2_join_operation(uuid, uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_join_operation(uuid, uuid, text, text, text)
  to service_role;

revoke all on function public.ride_api_v2_start_ride_operation(uuid, uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.ride_api_v2_start_ride_operation(uuid, uuid, text, uuid)
  to service_role;
