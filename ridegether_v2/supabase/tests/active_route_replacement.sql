begin;

select no_plan();

select has_column('public', 'ride_routes', 'waypoints', 'route versions store ordered waypoints');

select has_function(
  'public', 'ride_api_v2_replace_active_route',
  array['uuid', 'uuid', 'integer', 'uuid', 'text', 'jsonb'],
  'the replacement RPC exists'
);

select ok(
  not has_function_privilege(
    'authenticated',
    to_regprocedure('public.ride_api_v2_replace_active_route(uuid,uuid,integer,uuid,text,jsonb)'),
    'execute'
  ),
  'authenticated clients cannot call the replacement RPC directly'
);

insert into auth.users (id, email)
values
  ('63000000-0000-0000-0000-000000000001', 'replace-leader@example.test'),
  ('63000000-0000-0000-0000-000000000002', 'replace-rider@example.test');

insert into public.rides (
  id, code, leader_user_id, origin_name, origin_lat, origin_lng,
  destination_name, destination_lat, destination_lng
)
values (
  '63000000-0000-0000-0000-000000000003', 'RPC-EDIT',
  '63000000-0000-0000-0000-000000000001', 'Original start', 12, 77,
  'Old destination', 13, 78
);

insert into public.ride_members (ride_id, user_id, display_name, role)
values
  ('63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001', 'Leader', 'leader'),
  ('63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000002', 'Rider', 'rider');

do $$
begin
  perform public.ride_api_v2_select_route(
    '63000000-0000-0000-0000-000000000003',
    '63000000-0000-0000-0000-000000000001', 'old-token', 'old-polyline', 5000, 600
  );
end
$$;

select is((
  select waypoints from public.ride_routes
  where ride_id = '63000000-0000-0000-0000-000000000003' and version = 1
), '[]'::jsonb, 'legacy route versions default to no waypoints');

update public.rides
set status = 'active', started_at = now()
where id = '63000000-0000-0000-0000-000000000003';

-- The test invokes the real RPC. The helper only fixes the repeatable payload.
create function pg_temp.replace_route(actor uuid, operation uuid, request_hash text)
returns integer
language plpgsql
as $$
begin
  return (
    select version from public.ride_api_v2_replace_active_route(
      '63000000-0000-0000-0000-000000000003', actor, 1, operation, request_hash,
      '{"routeToken":"new-token","encodedPolyline":"new-polyline","distanceM":6000,"durationS":900,"originLat":12.2,"originLng":77.2,"destinationPlaceId":"new-place","destinationName":"New destination","destinationLat":14,"destinationLng":79}'::jsonb
    )
  );
end
$$;

select throws_ok(
  $$select pg_temp.replace_route('63000000-0000-0000-0000-000000000002', '63000000-0000-0000-0000-000000000004', repeat('a', 64))$$,
  'P0001', 'leader_only', 'members cannot change the canonical route'
);

select results_eq(
  $$select pg_temp.replace_route('63000000-0000-0000-0000-000000000001', '63000000-0000-0000-0000-000000000004', repeat('a', 64))$$,
  array[2], 'leader replacement creates version 2'
);

select results_eq(
  $$select pg_temp.replace_route('63000000-0000-0000-0000-000000000001', '63000000-0000-0000-0000-000000000004', repeat('a', 64))$$,
  array[2], 'exact replay returns version 2 despite the old base version'
);

select throws_ok(
  $$select pg_temp.replace_route('63000000-0000-0000-0000-000000000001', '63000000-0000-0000-0000-000000000004', repeat('b', 64))$$,
  'P0001', 'operation_id_conflict', 'a reused UUID cannot apply different input'
);

select throws_ok(
  $$select pg_temp.replace_route('63000000-0000-0000-0000-000000000001', '63000000-0000-0000-0000-000000000005', repeat('a', 64))$$,
  'P0001', 'route_version_mismatch', 'a competing operation on the old version loses'
);

select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    2, '63000000-0000-0000-0000-000000000005', repeat('c', 64), '{}'::jsonb
  )$$,
  'P0001', 'route_candidate_required', 'an incomplete candidate leaves the prior route usable'
);

select is((
  select count(*) from public.ride_routes
  where ride_id = '63000000-0000-0000-0000-000000000003'
), 2::bigint, 'only one new route row exists');

select results_eq(
  $$select active_route_version, destination_name, destination_place_id, origin_name, status
    from public.rides where id = '63000000-0000-0000-0000-000000000003'$$,
  $$values (2, 'New destination'::text, 'new-place'::text, 'Original start'::text, 'active'::text)$$,
  'route pointer and destination change without changing original origin or ride status'
);

select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    2, '63000000-0000-0000-0000-000000000006', repeat('d', 64),
    '{"expectedStopIndex":null,"waypoints":[]}'::jsonb
  )$$, 'P0001', 'stop_progress_changed', 'a supplied snapshot must be valid even on a zero-stop route'
);

select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    2, '63000000-0000-0000-0000-000000000006', repeat('d', 64),
    '{"waypoints":[{}]}'::jsonb
  )$$, 'P0001', 'stop_progress_changed', 'a new stop requires preview progress evidence'
);

select results_eq(
  $$select version from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003',
    '63000000-0000-0000-0000-000000000001',
    2,
    '63000000-0000-0000-0000-000000000006',
    repeat('d', 64),
    '{"routeToken":"multi-token","encodedPolyline":"multi-polyline","distanceM":7000,"durationS":1000,"originLat":12.3,"originLng":77.3,"destinationPlaceId":"final-place","destinationName":"Final destination","destinationLat":15,"destinationLng":80,"expectedStopIndex":0,"waypoints":[{"placeId":"fuel-place","name":"Fuel stop","lat":13,"lng":78}]}'::jsonb
  )$$,
  array[3], 'a route replacement stores the next itinerary version'
);

select is((
  select waypoints from public.ride_routes
  where ride_id = '63000000-0000-0000-0000-000000000003' and version = 3
), '[{"placeId":"fuel-place","name":"Fuel stop","lat":13,"lng":78}]'::jsonb,
  'waypoint order and coordinates are stored on the immutable route version');

select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003',
    '63000000-0000-0000-0000-000000000001',
    3,
    '63000000-0000-0000-0000-000000000007',
    repeat('e', 64),
    '{"routeToken":"bad-token","encodedPolyline":"bad-polyline","distanceM":7000,"durationS":1000,"originLat":12.3,"originLng":77.3,"destinationPlaceId":"final-place","destinationName":"Final destination","destinationLat":15,"destinationLng":80,"expectedStopIndex":0,"waypoints":[{"placeId":"bad-place","name":"Bad stop","lat":91,"lng":78}]}'::jsonb
  )$$,
  'P0001', 'invalid_waypoints', 'out-of-range waypoints are rejected'
);

select is((
  select destination_name from public.ride_routes
  where ride_id = '63000000-0000-0000-0000-000000000003' and version = 1
), 'Old destination', 'the previous route version stays intact');

select is((
  select count(*) from public.ride_members
  where ride_id = '63000000-0000-0000-0000-000000000003' and left_at is null
), 2::bigint, 'both riders remain in the same ride');

select ok(
  has_function_privilege(
    'service_role',
    to_regprocedure('public.ride_api_v2_replace_active_route(uuid,uuid,integer,uuid,text,jsonb)'),
    'execute'
  ),
  'the Edge Function server role can call the replacement RPC'
);

select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    3, '63000000-0000-0000-0000-000000000009', repeat('1', 64), '{"waypoints":[]}'
  )$$, 'P0001', 'stop_progress_changed', 'removing existing stops requires progress evidence'
);
select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    3, '63000000-0000-0000-0000-000000000009', repeat('1', 64), '{"waypoints":[],"expectedStopIndex":"0"}'
  )$$, 'P0001', 'stop_progress_changed', 'string progress evidence is invalid'
);
select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    3, '63000000-0000-0000-0000-000000000009', repeat('1', 64), '{"waypoints":[],"expectedStopIndex":0.5}'
  )$$, 'P0001', 'stop_progress_changed', 'fractional progress evidence is invalid'
);

do $$
begin
  perform public.ride_api_v2_update_route_progress(
    '63000000-0000-0000-0000-000000000003',
    '63000000-0000-0000-0000-000000000001',
    3, 0, 'skip', '63000000-0000-0000-0000-000000000008', repeat('f', 64)
  );
end
$$;

select is((
  select next_stop_index from public.ride_route_progress
  where ride_id = '63000000-0000-0000-0000-000000000003'
), 1, 'stop progress advances without changing the route version');

select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003',
    '63000000-0000-0000-0000-000000000001',
    3, '63000000-0000-0000-0000-000000000009', repeat('1', 64),
    '{"routeToken":"stale-token","encodedPolyline":"stale-polyline","distanceM":7000,"durationS":1000,"originLat":12.3,"originLng":77.3,"destinationPlaceId":"final-place","destinationName":"Final destination","destinationLat":15,"destinationLng":80,"expectedStopIndex":0,"waypoints":[{"placeId":"fuel-place","name":"Fuel stop","lat":13,"lng":78}]}'::jsonb
  )$$,
  'P0001', 'stop_progress_changed',
  'a preview made before the stop was skipped cannot restore it'
);

select is((
  select active_route_version from public.rides
  where id = '63000000-0000-0000-0000-000000000003'
), 3, 'stale replacement leaves the active route unchanged');

select results_eq(
  $$select version from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    3, '63000000-0000-0000-0000-000000000010', repeat('2', 64),
    '{"routeToken":"fresh","encodedPolyline":"fresh","distanceM":1000,"durationS":100,"originLat":12,"originLng":77,"destinationName":"Final destination","destinationLat":15,"destinationLng":80,"expectedStopIndex":1,"waypoints":[{"placeId":"next","name":"Next","lat":13,"lng":78}]}'
  )$$, array[4], 'a fresh preview can replace the route after progress advances'
);

select public.ride_api_v2_update_route_progress(
  '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
  4, 0, 'arrive', '63000000-0000-0000-0000-000000000011', repeat('3', 64)
);
select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    4, '63000000-0000-0000-0000-000000000012', repeat('4', 64), '{"expectedStopIndex":0,"waypoints":[]}'
  )$$, 'P0001', 'stop_waiting', 'a new replacement cannot discard waiting state'
);
select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000002',
    4, '63000000-0000-0000-0000-000000000012', repeat('4', 64), '{}'
  )$$, 'P0001', 'leader_only', 'authorization precedes the waiting guard'
);
select results_eq(
  $$select version from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    3, '63000000-0000-0000-0000-000000000010', repeat('2', 64), '{}'
  )$$, array[4], 'successful operation replays while the replacement route is waiting'
);
select throws_ok(
  $$select * from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    3, '63000000-0000-0000-0000-000000000010', repeat('5', 64), '{}'
  )$$, 'P0001', 'operation_id_conflict', 'waiting does not hide a replay conflict'
);

select public.ride_api_v2_update_route_progress(
  '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
  4, 0, 'skip', '63000000-0000-0000-0000-000000000013', repeat('6', 64)
);
set local role service_role;
select results_eq(
  $$select version from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    4, '63000000-0000-0000-0000-000000000014', repeat('7', 64),
    '{"routeToken":"after-skip","encodedPolyline":"after-skip","distanceM":1000,"durationS":100,"originLat":12,"originLng":77,"destinationName":"Final destination","destinationLat":15,"destinationLng":80,"expectedStopIndex":1,"waypoints":[]}'
  )$$, array[5], 'service role can replace after the leader skips with a fresh snapshot'
);
select results_eq(
  $$select version from public.ride_api_v2_replace_active_route(
    '63000000-0000-0000-0000-000000000003', '63000000-0000-0000-0000-000000000001',
    3, '63000000-0000-0000-0000-000000000010', repeat('2', 64), '{}'
  )$$, array[4], 'successful operation replays after stop progress and route version change'
);
reset role;

update public.ride_members
set left_at = now()
where ride_id = '63000000-0000-0000-0000-000000000003' and role = 'leader';

select throws_ok(
  $$select pg_temp.replace_route('63000000-0000-0000-0000-000000000001', '63000000-0000-0000-0000-000000000004', repeat('a', 64))$$,
  'P0001', 'not_a_member', 'replay also requires a current leader membership'
);

select * from finish();
rollback;
