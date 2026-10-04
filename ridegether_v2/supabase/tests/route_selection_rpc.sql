begin;

select plan(8);

select ok(
  exists (
    select 1
    from supabase_migrations.schema_migrations
    where version = '20261001000000'
  ),
  'the select-route RPC migration is part of the applied sequence'
);

select has_function(
  'public',
  'ride_api_v2_select_route',
  array['uuid', 'uuid', 'text', 'text', 'integer', 'integer'],
  'the Edge Function select-route RPC exists'
);

select ok(
  not has_function_privilege(
    'authenticated',
    'public.ride_api_v2_select_route(uuid,uuid,text,text,integer,integer)',
    'execute'
  ),
  'authenticated clients cannot call the select-route RPC directly'
);

select ok(
  has_function_privilege(
    'service_role',
    'public.ride_api_v2_select_route(uuid,uuid,text,text,integer,integer)',
    'execute'
  ),
  'ride-api-v2 can call the select-route RPC'
);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values
  ('00000000-0000-0000-0000-000000000000', '30000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'route-rpc-leader@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '30000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'route-rpc-rider@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now());

insert into public.rides (
  id, code, leader_user_id, status,
  origin_place_id, origin_name, origin_lat, origin_lng,
  destination_place_id, destination_name, destination_lat, destination_lng,
  travel_mode
)
values (
  '31000000-0000-0000-0000-000000000001', 'RPC-ROUTE',
  '30000000-0000-0000-0000-000000000001', 'waiting',
  'origin-rpc', 'Origin RPC', 12.1, 77.1,
  'destination-rpc', 'Destination RPC', 12.2, 77.2,
  'TWO_WHEELER'
);

create temporary table selected_route as
select *
from public.ride_api_v2_select_route(
  '31000000-0000-0000-0000-000000000001',
  '30000000-0000-0000-0000-000000000001',
  'route-token-rpc',
  'encoded-polyline-rpc',
  12000,
  2400
);

select is(
  (select count(*) from selected_route),
  1::bigint,
  'leader route selection returns one canonical route'
);

select is(
  (select count(*) from public.ride_routes where ride_id = '31000000-0000-0000-0000-000000000001'),
  1::bigint,
  'leader route selection inserts one route row'
);

select is(
  (select active_route_version from public.rides where id = '31000000-0000-0000-0000-000000000001'),
  1,
  'leader route selection activates the inserted route version'
);

select throws_ok(
  $$
    select *
    from public.ride_api_v2_select_route(
      '31000000-0000-0000-0000-000000000001',
      '30000000-0000-0000-0000-000000000002',
      'other-token',
      'other-polyline',
      13000,
      2500
    )
  $$,
  'P0001',
  'leader_only',
  'a non-leader cannot select the route'
);

select * from finish();
rollback;
