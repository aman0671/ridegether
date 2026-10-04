begin;

select plan(47);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'car-leader-a@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'car-leader-b@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'car-leader-c@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'car-cleanup@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-000000000005', 'authenticated', 'authenticated', 'car-rider@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '10000000-0000-0000-0000-000000000006', 'authenticated', 'authenticated', 'car-route-leader@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now());

select ok(
  exists (
    select 1
    from supabase_migrations.schema_migrations
    where version = '20260929000000'
  ),
  'the operation-journal migration is part of the applied migration sequence'
);

select has_table(
  'private',
  'ride_client_operations',
  'the independent Create-operation journal exists'
);

select ok(
  not has_table_privilege(
    'authenticated',
    'private.ride_client_operations',
    'select'
  ),
  'authenticated clients cannot read the private operation journal directly'
);

create temporary table first_create as
select public.ride_api_v2_create(
  '10000000-0000-0000-0000-000000000001',
  'CAR-A-01',
  '20000000-0000-0000-0000-000000000001',
  repeat('a', 64),
  '{
    "displayName":"Leader A",
    "name":"Operation A",
    "originPlaceId":"origin-a",
    "originName":"Origin A",
    "originLat":10.0,
    "originLng":20.0,
    "destinationPlaceId":"destination-a",
    "destinationName":"Destination A",
    "destinationLat":11.0,
    "destinationLng":21.0,
    "travelMode":"TWO_WHEELER",
    "behindThresholdM":800
  }'::jsonb
) as result;

select is(
  (select result->>'status' from first_create),
  'succeeded',
  'existing Create behavior succeeds through the operation journal'
);

select is(
  (select count(*) from private.ride_client_operations
   where user_id = '10000000-0000-0000-0000-000000000001'),
  1::bigint,
  'Create records exactly one independent operation row'
);

select is(
  (select count(*) from public.rides
   where id = ((select result->>'rideId' from first_create))::uuid),
  1::bigint,
  'Create inserts the ride'
);

select is(
  (select count(*) from public.ride_members
   where id = ((select result->>'memberId' from first_create))::uuid
     and role = 'leader'),
  1::bigint,
  'Create inserts the leader membership'
);

select is(
  (select count(*) from public.ride_access
   where ride_id = ((select result->>'rideId' from first_create))::uuid
     and user_id = '10000000-0000-0000-0000-000000000001'),
  1::bigint,
  'Create grants the leader access'
);

create temporary table exact_replay as
select public.ride_api_v2_create(
  '10000000-0000-0000-0000-000000000001',
  'CAR-A-01',
  '20000000-0000-0000-0000-000000000001',
  repeat('a', 64),
  '{
    "displayName":"Leader A",
    "name":"Operation A",
    "originPlaceId":"origin-a",
    "originName":"Origin A",
    "originLat":10.0,
    "originLng":20.0,
    "destinationPlaceId":"destination-a",
    "destinationName":"Destination A",
    "destinationLat":11.0,
    "destinationLng":21.0,
    "travelMode":"TWO_WHEELER",
    "behindThresholdM":800
  }'::jsonb
) as result;

select is(
  (select result->>'rideId' from exact_replay),
  (select result->>'rideId' from first_create),
  'an exact replay returns the original ride id'
);

select is(
  (select result->>'memberId' from exact_replay),
  (select result->>'memberId' from first_create),
  'an exact replay returns the original member id'
);

select is(
  (select count(*) from public.rides where code = 'CAR-A-01'),
  1::bigint,
  'an exact replay does not create another ride'
);

select throws_ok(
  $$select public.ride_api_v2_create(
      '10000000-0000-0000-0000-000000000001',
      'CAR-A-01',
      '20000000-0000-0000-0000-000000000001',
      repeat('b', 64),
      '{"displayName":"Leader A"}'::jsonb
    )$$,
  'P0001',
  'operation_id_conflict',
  'the same operation UUID with a different request hash conflicts'
);

select is(
  public.ride_api_v2_get_create_operation(
    '10000000-0000-0000-0000-000000000002',
    '20000000-0000-0000-0000-000000000001'
  ),
  null::jsonb,
  'another user cannot recover the first user operation'
);

create temporary table second_user_create as
select public.ride_api_v2_create(
  '10000000-0000-0000-0000-000000000002',
  'CAR-B-01',
  '20000000-0000-0000-0000-000000000001',
  repeat('c', 64),
  '{
    "displayName":"Leader B",
    "originPlaceId":"origin-b",
    "originName":"Origin B",
    "originLat":12.0,
    "originLng":22.0,
    "destinationPlaceId":"destination-b",
    "destinationName":"Destination B",
    "destinationLat":13.0,
    "destinationLng":23.0,
    "travelMode":"DRIVE",
    "behindThresholdM":900
  }'::jsonb
) as result;

select isnt(
  (select result->>'rideId' from second_user_create),
  (select result->>'rideId' from first_create),
  'the same UUID for another user creates a separate user-scoped operation'
);

select is(
  (select count(*) from private.ride_client_operations
   where operation_id = '20000000-0000-0000-0000-000000000001'),
  2::bigint,
  'operation UUID ownership is isolated by user'
);

select lives_ok(
  format(
    'select public.ride_api_v2_end_ride(%L, %L)',
    (select result->>'rideId' from first_create),
    '10000000-0000-0000-0000-000000000001'
  ),
  'the leader can end the created ride'
);

select is(
  (select count(*) from public.rides
   where id = ((select result->>'rideId' from first_create))::uuid),
  0::bigint,
  'ending the ride deletes the ride'
);

select is(
  (select count(*) from private.ride_client_operations
   where user_id = '10000000-0000-0000-0000-000000000001'
     and operation_id = '20000000-0000-0000-0000-000000000001'),
  1::bigint,
  'ending the ride preserves its replay-protection row'
);

select ok(
  (public.ride_api_v2_get_create_operation(
    '10000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000001'
  )->>'rideId') = (select result->>'rideId' from first_create)
  and not (
    public.ride_api_v2_get_create_operation(
      '10000000-0000-0000-0000-000000000001',
      '20000000-0000-0000-0000-000000000001'
    )->>'resultAvailable'
  )::boolean,
  'post-deletion recovery retains original ids without claiming live ride data'
);

insert into private.ride_client_operations (
  user_id, operation_id, operation_type, request_hash, status, expires_at
)
values (
  '10000000-0000-0000-0000-000000000003',
  '20000000-0000-0000-0000-000000000003',
  'create',
  repeat('d', 64),
  'failed',
  now() - interval '1 second'
);

select is(
  private.delete_expired_ride_client_operations(),
  1::bigint,
  'the retention cleanup deletes expired operation rows'
);

select is(
  (select count(*) from private.ride_client_operations
   where operation_id = '20000000-0000-0000-0000-000000000003'),
  0::bigint,
  'expired operation rows remain deleted'
);

update private.pending_identity_cleanup
set delete_linked_account = true
where user_id = '10000000-0000-0000-0000-000000000001';

select is(
  (select count(*) from private.ride_client_operations
   where user_id = '10000000-0000-0000-0000-000000000001'),
  0::bigint,
  'confirmed account cleanup removes the user operation rows'
);

insert into private.ride_client_operations (
  user_id, operation_id, operation_type, request_hash, status
)
values (
  '10000000-0000-0000-0000-000000000004',
  '20000000-0000-0000-0000-000000000004',
  'create',
  repeat('e', 64),
  'failed'
);

delete from auth.users
where id = '10000000-0000-0000-0000-000000000004';

select is(
  (select count(*) from private.ride_client_operations
   where user_id = '10000000-0000-0000-0000-000000000004'),
  0::bigint,
  'Auth user deletion cascades to operation rows'
);

create temporary table third_user_create as
select public.ride_api_v2_create(
  '10000000-0000-0000-0000-000000000003',
  'CAR-C-01',
  '20000000-0000-0000-0000-000000000005',
  repeat('f', 64),
  '{
    "displayName":"Leader C",
    "originPlaceId":"origin-c",
    "originName":"Origin C",
    "originLat":14.0,
    "originLng":24.0,
    "destinationPlaceId":"destination-c",
    "destinationName":"Destination C",
    "destinationLat":15.0,
    "destinationLng":25.0,
    "travelMode":"TWO_WHEELER",
    "behindThresholdM":800
  }'::jsonb
) as result;

create temporary table first_join as
select *
from public.ride_api_v2_join(
  ((select result->>'rideId' from third_user_create))::uuid,
  '10000000-0000-0000-0000-000000000005',
  'Car Rider'
);

create temporary table repeated_join as
select *
from public.ride_api_v2_join(
  ((select result->>'rideId' from third_user_create))::uuid,
  '10000000-0000-0000-0000-000000000005',
  'Car Rider Returns'
);

select is(
  (select id from repeated_join),
  (select id from first_join),
  'repeated Join returns the original membership id'
);

select is(
  (select count(*) from public.ride_members
   where ride_id = ((select result->>'rideId' from third_user_create))::uuid
     and user_id = '10000000-0000-0000-0000-000000000005'),
  1::bigint,
  'repeated Join keeps one membership row'
);

select is(
  (select count(*) from public.ride_access
   where ride_id = ((select result->>'rideId' from third_user_create))::uuid
     and user_id = '10000000-0000-0000-0000-000000000005'),
  1::bigint,
  'repeated Join keeps one active access row'
);

select has_function(
  'public',
  'ride_api_v2_get_client_operation',
  array['uuid', 'uuid', 'text'],
  'typed client operations can be recovered'
);

select has_function(
  'public',
  'ride_api_v2_join_operation',
  array['uuid', 'uuid', 'text', 'text', 'text'],
  'Join has an idempotent operation RPC'
);

select has_function(
  'public',
  'ride_api_v2_start_ride',
  array['uuid', 'uuid'],
  'the ordinary phone Start RPC exists in the migration sequence'
);

select has_function(
  'public',
  'ride_api_v2_start_ride_operation',
  array['uuid', 'uuid', 'text', 'uuid'],
  'Android Auto Start has a typed idempotent operation RPC'
);

create temporary table route_create as
select public.ride_api_v2_create(
  '10000000-0000-0000-0000-000000000006',
  'CAR-D-01',
  '20000000-0000-0000-0000-000000000006',
  repeat('1', 64),
  '{
    "displayName":"Route Leader",
    "originPlaceId":"origin-d",
    "originName":"Origin D",
    "originLat":16.0,
    "originLng":26.0,
    "destinationPlaceId":"destination-d",
    "destinationName":"Destination D",
    "destinationLat":17.0,
    "destinationLng":27.0,
    "travelMode":"TWO_WHEELER",
    "behindThresholdM":800,
    "selectedRoute":{
      "routeToken":"prepared-route-token",
      "encodedPolyline":"prepared-polyline",
      "distanceM":12345,
      "durationS":2345
    }
  }'::jsonb
) as result;

select is(
  (select result->'ride'->>'status' from route_create),
  'waiting',
  'Create with a prepared route still enters the waiting room'
);

select is(
  (select (result->'ride'->>'active_route_version')::integer from route_create),
  1,
  'Create selects the prepared route as version one'
);

select is(
  (select result->'activeRoute'->>'route_token' from route_create),
  'prepared-route-token',
  'Create returns the prepared active route'
);

create temporary table operation_join as
select public.ride_api_v2_join_operation(
  '10000000-0000-0000-0000-000000000005',
  '20000000-0000-0000-0000-000000000007',
  repeat('2', 64),
  'CAR-D-01',
  'Car Join Rider'
) as result;

select is(
  (select result->>'status' from operation_join),
  'succeeded',
  'typed Join operation succeeds'
);

select is(
  (select operation_type from private.ride_client_operations
   where user_id = '10000000-0000-0000-0000-000000000005'
     and operation_id = '20000000-0000-0000-0000-000000000007'),
  'join',
  'Join persists its operation type'
);

select is(
  public.ride_api_v2_join_operation(
    '10000000-0000-0000-0000-000000000005',
    '20000000-0000-0000-0000-000000000007',
    repeat('2', 64),
    'CAR-D-01',
    'Car Join Rider'
  )->>'memberId',
  (select result->>'memberId' from operation_join),
  'exact Join replay returns the original membership'
);

select throws_ok(
  $$select public.ride_api_v2_join_operation(
      '10000000-0000-0000-0000-000000000005',
      '20000000-0000-0000-0000-000000000007',
      repeat('3', 64),
      'CAR-D-01',
      'Changed Rider'
    )$$,
  'P0001',
  'operation_id_conflict',
  'Join rejects conflicting reuse of its operation UUID'
);

create temporary table phone_start as
select * from public.ride_api_v2_start_ride(
  ((select result->>'rideId' from route_create))::uuid,
  '10000000-0000-0000-0000-000000000006'
);

select is(
  (select status from phone_start),
  'active',
  'phone Start performs the waiting-to-active transition'
);

create temporary table car_start as
select public.ride_api_v2_start_ride_operation(
  '10000000-0000-0000-0000-000000000006',
  '20000000-0000-0000-0000-000000000008',
  repeat('4', 64),
  ((select result->>'rideId' from route_create))::uuid
) as result;

select is(
  (select result->'ride'->>'status' from car_start),
  'active',
  'car Start converges on the phone-started ActiveRide'
);

select is(
  (select (result->'ride'->>'started_at')::timestamptz from car_start),
  (select started_at from phone_start),
  'phone and car Start do not duplicate the lifecycle timestamp side effect'
);

select is(
  (select operation_type from private.ride_client_operations
   where user_id = '10000000-0000-0000-0000-000000000006'
     and operation_id = '20000000-0000-0000-0000-000000000008'),
  'start',
  'Start persists its explicit operation type'
);

select is(
  public.ride_api_v2_get_client_operation(
    '10000000-0000-0000-0000-000000000006',
    '20000000-0000-0000-0000-000000000008',
    'start'
  )->>'operationType',
  'start',
  'Start recovery remains typed as Start'
);

select is(
  public.ride_api_v2_get_client_operation(
    '10000000-0000-0000-0000-000000000006',
    '20000000-0000-0000-0000-000000000008',
    'start'
  )->'ride'->>'status',
  'active',
  'Start recovery returns the authoritative active ride'
);

select is(
  public.ride_api_v2_get_client_operation(
    '10000000-0000-0000-0000-000000000005',
    '20000000-0000-0000-0000-000000000008',
    'start'
  ),
  null::jsonb,
  'another user cannot recover a Start operation'
);

select is(
  public.ride_api_v2_get_client_operation(
    '10000000-0000-0000-0000-000000000006',
    '20000000-0000-0000-0000-000000000008',
    'create'
  ),
  null::jsonb,
  'a typed Start operation cannot be interpreted as Create'
);

select is(
  public.ride_api_v2_start_ride_operation(
    '10000000-0000-0000-0000-000000000006',
    '20000000-0000-0000-0000-000000000008',
    repeat('4', 64),
    ((select result->>'rideId' from route_create))::uuid
  )->>'rideId',
  (select result->>'rideId' from route_create),
  'Start retry reuses the same UUID and returns the original result'
);

select is(
  (select count(*) from private.ride_client_operations
   where user_id = '10000000-0000-0000-0000-000000000006'
     and operation_id = '20000000-0000-0000-0000-000000000008'),
  1::bigint,
  'Start retry keeps one operation record'
);

select * from finish();
rollback;
