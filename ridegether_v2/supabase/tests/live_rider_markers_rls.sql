begin;

select plan(7);

-- Three authenticated users: an avatar owner, a rider on the same active ride,
-- and a rider on an unrelated active ride.
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'avatar-owner@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'shared-rider@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'unrelated-rider@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now());

insert into public.rides (
  id, code, leader_user_id, status, origin_name, origin_lat, origin_lng,
  destination_name, destination_lat, destination_lng
)
values
  ('00000000-0000-0000-0000-000000000101', 'shared-ride', '00000000-0000-0000-0000-000000000001', 'active', 'Origin', 0, 0, 'Destination', 1, 1),
  ('00000000-0000-0000-0000-000000000102', 'other-ride', '00000000-0000-0000-0000-000000000003', 'active', 'Origin', 0, 0, 'Destination', 1, 1);

insert into public.ride_members (id, ride_id, user_id, display_name, role)
values
  ('00000000-0000-0000-0000-000000000201', '00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000001', 'Avatar owner', 'leader'),
  ('00000000-0000-0000-0000-000000000202', '00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000002', 'Shared rider', 'rider'),
  ('00000000-0000-0000-0000-000000000203', '00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000003', 'Unrelated rider', 'leader');

insert into public.ride_access (ride_id, user_id, member_id)
values
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000201'),
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000202'),
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000203');

insert into storage.objects (id, bucket_id, name, owner, owner_id)
values (
  '00000000-0000-0000-0000-000000000301',
  'ride-avatars',
  '00000000-0000-0000-0000-000000000001/avatar.png',
  '00000000-0000-0000-0000-000000000001',
  '00000000-0000-0000-0000-000000000001'
);

-- The shared rider can see the owner's avatar through active shared access.
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select is(
  (select count(*) from storage.objects where bucket_id = 'ride-avatars'),
  1::bigint,
  'a same-ride rider can select the owner avatar'
);

-- Broadcast authorization is evaluated against the requested Realtime topic.
select set_config('realtime.topic', 'ride:00000000-0000-0000-0000-000000000101:live', true);
select lives_ok(
  $$insert into realtime.messages (topic, extension, payload, event, private)
      values ('ride:00000000-0000-0000-0000-000000000101:live', 'broadcast', '{}'::jsonb, 'location', true)$$,
  'a same-ride rider can insert a broadcast for the shared ride topic'
);
select is(
  (select count(*) from realtime.messages where extension = 'broadcast'),
  1::bigint,
  'a same-ride rider can select broadcasts for the shared ride topic'
);

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select is(
  (select count(*) from storage.objects where bucket_id = 'ride-avatars'),
  0::bigint,
  'an unrelated rider cannot select the owner avatar'
);
select set_config('realtime.topic', 'ride:00000000-0000-0000-0000-000000000101:live', true);
select is(
  (select count(*) from realtime.messages where extension = 'broadcast'),
  0::bigint,
  'an unrelated rider cannot select broadcasts for another ride topic'
);
select throws_ok(
  $$insert into realtime.messages (topic, extension, payload, event, private)
      values ('ride:00000000-0000-0000-0000-000000000101:live', 'broadcast', '{}'::jsonb, 'location', true)$$,
  '42501',
  null,
  'an unrelated rider cannot insert a broadcast for another ride topic'
);

reset role;
select is(
  (select public.ride_members.avatar_path is null
   from public.ride_members
   where id = '00000000-0000-0000-0000-000000000201'),
  true,
  'ride members expose a nullable avatar path'
);

select * from finish();
rollback;
