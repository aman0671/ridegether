begin;

select plan(20);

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

insert into storage.objects (id, bucket_id, name, owner_id)
values
  ('00000000-0000-0000-0000-000000000301', 'ride-avatars', '00000000-0000-0000-0000-000000000001/avatar.jpg', '00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000302', 'ride-avatars', '00000000-0000-0000-0000-000000000001/sibling.jpg', '00000000-0000-0000-0000-000000000001');

select private.send_to_active_ride_members('{}'::jsonb, 'ridegether-rls-location', '00000000-0000-0000-0000-000000000101');

-- The owner may only read and mutate the canonical avatar object.
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select is(
  (select count(*) from storage.objects where name = '00000000-0000-0000-0000-000000000001/avatar.jpg'),
  1::bigint,
  'the owner can select the canonical avatar'
);
select is(
  (select count(*) from storage.objects where name = '00000000-0000-0000-0000-000000000001/sibling.jpg'),
  0::bigint,
  'the owner cannot select a sibling object'
);
-- Supabase Storage sets this transaction flag before its API deletes the
-- metadata row. Direct SQL deletes are otherwise rejected before RLS runs.
select set_config('storage.allow_delete_query', 'true', true);
select lives_ok(
  $$delete from storage.objects where id = '00000000-0000-0000-0000-000000000301'$$,
  'the owner can delete the canonical avatar'
);
select is(
  (select count(*) from storage.objects where name = '00000000-0000-0000-0000-000000000001/avatar.jpg'),
  0::bigint,
  'the owner delete removes the canonical avatar'
);
select lives_ok(
  $$insert into storage.objects (id, bucket_id, name, owner_id)
      values ('00000000-0000-0000-0000-000000000301', 'ride-avatars', '00000000-0000-0000-0000-000000000001/avatar.jpg', '00000000-0000-0000-0000-000000000001')$$,
  'the owner can insert the canonical avatar'
);
select lives_ok(
  $$update storage.objects
      set name = '00000000-0000-0000-0000-000000000001/avatar.jpg'
      where id = '00000000-0000-0000-0000-000000000301'$$,
  'the owner can update the canonical avatar'
);

-- A same-ride rider sees only the canonical avatar and can use the ride topic.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select is(
  (select count(*) from storage.objects where name = '00000000-0000-0000-0000-000000000001/avatar.jpg'),
  1::bigint,
  'a same-ride rider can select the owner avatar'
);
select is(
  (select count(*) from storage.objects where name = '00000000-0000-0000-0000-000000000001/sibling.jpg'),
  0::bigint,
  'a same-ride rider cannot select a sibling object'
);
select set_config('realtime.topic', 'ride:00000000-0000-0000-0000-000000000101:member:00000000-0000-0000-0000-000000000202:live', true);
select throws_ok(
  $$insert into realtime.messages (topic, extension, payload, event, private)
        values ('ride:00000000-0000-0000-0000-000000000101:member:00000000-0000-0000-0000-000000000202:live', 'broadcast', '{}'::jsonb, 'ridegether-rls-location', true)$$,
      '42501', null,
      'a same-ride rider cannot publish raw broadcasts'
);
select is(
  (select count(*)
   from realtime.messages
   where extension = 'broadcast'
    and topic = 'ride:00000000-0000-0000-0000-000000000101:member:00000000-0000-0000-0000-000000000202:live'
     and event = 'ridegether-rls-location'),
  1::bigint,
  'a same-ride rider can select broadcasts for its own inbox'
);
select is(
  (select count(*) from realtime.messages where event='ridegether-rls-location'
    and topic='ride:00000000-0000-0000-0000-000000000101:member:00000000-0000-0000-0000-000000000201:live'),
  0::bigint, 'an authorized inbox cannot be used to read a different inbox row'
);

-- An unrelated rider has neither avatar nor Broadcast access.
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select is(
  (select count(*) from storage.objects where name = '00000000-0000-0000-0000-000000000001/avatar.jpg'),
  0::bigint,
  'an unrelated rider cannot select the owner avatar'
);
select set_config('realtime.topic', 'ride:00000000-0000-0000-0000-000000000101:member:00000000-0000-0000-0000-000000000202:live', true);
select is(
  (select count(*)
   from realtime.messages
   where extension = 'broadcast'
    and topic = 'ride:00000000-0000-0000-0000-000000000101:member:00000000-0000-0000-0000-000000000202:live'
     and event = 'ridegether-rls-location'),
  0::bigint,
  'an unrelated rider cannot select broadcasts for another ride topic'
);
select throws_ok(
  $$insert into realtime.messages (topic, extension, payload, event, private)
      values ('ride:00000000-0000-0000-0000-000000000101:member:00000000-0000-0000-0000-000000000202:live', 'broadcast', '{}'::jsonb, 'ridegether-rls-location-denied', true)$$,
  '42501',
  null,
  'an unrelated rider cannot insert a broadcast for another ride topic'
);

-- Re-evaluate as a new authenticated context after the shared ride ends.
reset role;
update public.rides set status = 'ended' where id = '00000000-0000-0000-0000-000000000101';
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select is(
  (select count(*) from storage.objects where name = '00000000-0000-0000-0000-000000000001/avatar.jpg'),
  0::bigint,
  'a same-ride rider loses avatar access when the ride ends'
);
select set_config('realtime.topic', 'ride:00000000-0000-0000-0000-000000000101:live', true);
select is(
  (select count(*)
   from realtime.messages
   where extension = 'broadcast'
     and topic = 'ride:00000000-0000-0000-0000-000000000101:live'
     and event = 'ridegether-rls-location'),
  0::bigint,
  'a same-ride rider loses Broadcast access when the ride ends'
);

-- Re-evaluate in another fresh context after membership is removed.
reset role;
update public.rides set status = 'active' where id = '00000000-0000-0000-0000-000000000101';
delete from public.ride_access
where ride_id = '00000000-0000-0000-0000-000000000101'
  and user_id = '00000000-0000-0000-0000-000000000002';
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select is(
  (select count(*) from storage.objects where name = '00000000-0000-0000-0000-000000000001/avatar.jpg'),
  0::bigint,
  'a rider loses avatar access after ride access is removed'
);
select set_config('realtime.topic', 'ride:00000000-0000-0000-0000-000000000101:live', true);
select is(
  (select count(*)
   from realtime.messages
   where extension = 'broadcast'
     and topic = 'ride:00000000-0000-0000-0000-000000000101:live'
     and event = 'ridegether-rls-location'),
  0::bigint,
  'a rider loses Broadcast access after ride access is removed'
);
select throws_ok(
  $$insert into realtime.messages (topic, extension, payload, event, private)
      values ('ride:00000000-0000-0000-0000-000000000101:live', 'broadcast', '{}'::jsonb, 'ridegether-rls-location-removed', true)$$,
  '42501',
  null,
  'a rider cannot insert a broadcast after ride access is removed'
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
