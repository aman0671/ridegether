begin;

select plan(4);

select has_function(
  'public', 'ride_api_v2_select_route',
  array['uuid', 'uuid', 'text', 'text', 'integer', 'integer', 'jsonb'],
  'waypoint-aware route selection RPC exists'
);

insert into auth.users (id, email)
values ('64000000-0000-0000-0000-000000000001', 'waypoint-leader@example.test');

insert into public.rides (
  id, code, leader_user_id, origin_name, origin_lat, origin_lng,
  destination_name, destination_lat, destination_lng
)
values (
  '64000000-0000-0000-0000-000000000002', 'WAYP-1234',
  '64000000-0000-0000-0000-000000000001', 'Origin', 12, 77,
  'Destination', 14, 79
);

insert into public.ride_members (ride_id, user_id, display_name, role)
values (
  '64000000-0000-0000-0000-000000000002',
  '64000000-0000-0000-0000-000000000001',
  'Leader',
  'leader'
);

select results_eq(
  $$select version from public.ride_api_v2_select_route(
    '64000000-0000-0000-0000-000000000002',
    '64000000-0000-0000-0000-000000000001',
    'route-token', 'encoded-polyline', 5000, 600,
    '[{"placeId":"fuel-place","name":"Fuel stop","lat":13,"lng":78},{"placeId":"rest-place","name":"Rest stop","lat":13.5,"lng":78.5}]'::jsonb
  )$$,
  array[1],
  'leader route selection creates version one with waypoints'
);

select is(
  (select waypoints from public.ride_routes
   where ride_id = '64000000-0000-0000-0000-000000000002' and version = 1),
  '[{"placeId":"fuel-place","name":"Fuel stop","lat":13,"lng":78},{"placeId":"rest-place","name":"Rest stop","lat":13.5,"lng":78.5}]'::jsonb,
  'ordered waypoints are stored exactly on the route version'
);

select throws_ok(
  $$select * from public.ride_api_v2_select_route(
    '64000000-0000-0000-0000-000000000002',
    '64000000-0000-0000-0000-000000000001',
    'bad-token', 'bad-polyline', 5000, 600,
    '[{"placeId":"bad-place","name":"Bad stop","lat":91,"lng":78}]'::jsonb
  )$$,
  'P0001', 'invalid_waypoints',
  'out-of-range waypoint coordinates are rejected'
);

select * from finish();
rollback;
