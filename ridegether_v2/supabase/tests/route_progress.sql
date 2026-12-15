begin;

select plan(17);

select has_table('public', 'ride_route_progress', 'authoritative route progress table exists');
select has_table('public', 'ride_waypoint_arrivals', 'per-member waypoint arrivals exist');
select has_table('public', 'ride_route_progress_operations', 'route progress operations are journaled');

select has_function(
  'public', 'ride_api_v2_get_route_progress', array['uuid', 'integer'],
  'route progress read RPC exists'
);
select has_function(
  'public', 'ride_api_v2_update_route_progress',
  array['uuid', 'uuid', 'integer', 'integer', 'text', 'uuid', 'text'],
  'route progress mutation RPC exists'
);

insert into auth.users (id, email)
values
  ('65000000-0000-0000-0000-000000000001', 'progress-leader@example.test'),
  ('65000000-0000-0000-0000-000000000002', 'progress-rider@example.test');

insert into public.rides (
  id, code, leader_user_id, origin_name, origin_lat, origin_lng,
  destination_name, destination_lat, destination_lng
)
values (
  '65000000-0000-0000-0000-000000000003', 'STOP-1234',
  '65000000-0000-0000-0000-000000000001', 'Origin', 12, 77,
  'Destination', 14, 79
);

insert into public.ride_members (ride_id, user_id, display_name, role)
values
  ('65000000-0000-0000-0000-000000000003', '65000000-0000-0000-0000-000000000001', 'Leader', 'leader'),
  ('65000000-0000-0000-0000-000000000003', '65000000-0000-0000-0000-000000000002', 'Rider', 'rider');

select public.ride_api_v2_select_route(
  '65000000-0000-0000-0000-000000000003',
  '65000000-0000-0000-0000-000000000001',
  'stop-route-token', 'stop-route-polyline', 5000, 600,
  '[{"placeId":"fuel-place","name":"Fuel stop","lat":13,"lng":78},{"placeId":"rest-place","name":"Rest stop","lat":13.5,"lng":78.5}]'::jsonb
);

update public.rides
set status = 'active', started_at = now()
where id = '65000000-0000-0000-0000-000000000003';

select is(
  (public.ride_api_v2_get_route_progress('65000000-0000-0000-0000-000000000003', 1)->>'status'),
  'en_route', 'new route starts en route at its first stop'
);
select is(
  (public.ride_api_v2_get_route_progress('65000000-0000-0000-0000-000000000003', 1)->>'nextStopIndex')::integer,
  0, 'new route progress begins at stop zero'
);

select is(
  (public.ride_api_v2_update_route_progress(
    '65000000-0000-0000-0000-000000000003',
    '65000000-0000-0000-0000-000000000002', 1, 0, 'arrive',
    '65000000-0000-0000-0000-000000000010', repeat('a', 64)
  )->>'status'),
  'waiting', 'a member arrival moves the group to waiting'
);
select is(
  jsonb_array_length(public.ride_api_v2_get_route_progress(
    '65000000-0000-0000-0000-000000000003', 1
  )->'arrivedMemberIds'),
  1, 'arrived member is visible to the whole group'
);

select is(
  (public.ride_api_v2_update_route_progress(
    '65000000-0000-0000-0000-000000000003',
    '65000000-0000-0000-0000-000000000002', 1, 0, 'arrive',
    '65000000-0000-0000-0000-000000000010', repeat('a', 64)
  )->>'status'),
  'waiting', 'arrival retry replays the original result'
);

select throws_ok(
  $$select public.ride_api_v2_update_route_progress(
    '65000000-0000-0000-0000-000000000003',
    '65000000-0000-0000-0000-000000000002', 1, 0, 'resume',
    '65000000-0000-0000-0000-000000000011', repeat('b', 64)
  )$$,
  'P0001', 'leader_only', 'a rider cannot resume the group route'
);

select throws_ok(
  $$select public.ride_api_v2_update_route_progress(
    '65000000-0000-0000-0000-000000000003',
    '65000000-0000-0000-0000-000000000001', 1, 0, 'resume',
    '65000000-0000-0000-0000-000000000016', repeat('a', 64)
  )$$,
  'P0001', 'group_not_ready', 'leader cannot resume until all active riders arrive'
);

select public.ride_api_v2_update_route_progress(
  '65000000-0000-0000-0000-000000000003',
  '65000000-0000-0000-0000-000000000001', 1, 0, 'arrive',
  '65000000-0000-0000-0000-000000000017', repeat('b', 64)
);

select is(
  (public.ride_api_v2_update_route_progress(
    '65000000-0000-0000-0000-000000000003',
    '65000000-0000-0000-0000-000000000001', 1, 0, 'resume',
    '65000000-0000-0000-0000-000000000012', repeat('c', 64)
  )->>'nextStopIndex')::integer,
  1, 'leader resume advances the authoritative stop index'
);
select is(
  (public.ride_api_v2_update_route_progress(
    '65000000-0000-0000-0000-000000000003',
    '65000000-0000-0000-0000-000000000001', 1, 1, 'skip',
    '65000000-0000-0000-0000-000000000013', repeat('d', 64)
  )->>'nextStopIndex')::integer,
  2, 'leader skip advances to the following stop'
);
select throws_ok(
  $$select public.ride_api_v2_update_route_progress(
    '65000000-0000-0000-0000-000000000003',
    '65000000-0000-0000-0000-000000000001', 0, 0, 'resume',
    '65000000-0000-0000-0000-000000000014', repeat('e', 64)
  )$$,
  'P0001', 'route_version_mismatch', 'stale route progress cannot mutate current stops'
);

select results_eq(
  $$select route_version, next_stop_index, status
    from public.ride_route_progress
    where ride_id = '65000000-0000-0000-0000-000000000003'$$,
  $$values (1, 2, 'en_route'::text)$$,
  'route progress is persisted at the current stop'
);

select * from public.ride_api_v2_replace_active_route(
  '65000000-0000-0000-0000-000000000003',
  '65000000-0000-0000-0000-000000000001',
  1,
  '65000000-0000-0000-0000-000000000015',
  repeat('f', 64),
  '{"routeToken":"next-token","encodedPolyline":"next-polyline","distanceM":6000,"durationS":700,"originLat":12,"originLng":77,"destinationPlaceId":"next-destination","destinationName":"Next destination","destinationLat":15,"destinationLng":80,"expectedStopIndex":2,"waypoints":[{"placeId":"new-stop","name":"New stop","lat":13,"lng":78}]}'::jsonb
);

select results_eq(
  $$select route_version, next_stop_index, status
    from public.ride_route_progress
    where ride_id = '65000000-0000-0000-0000-000000000003'$$,
  $$values (2, 0, 'en_route'::text)$$,
  'replacing the route resets progress to the first stop of the new version'
);

select * from finish();
rollback;