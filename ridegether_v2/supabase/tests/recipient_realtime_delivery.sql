begin;
select no_plan();

insert into auth.users (id, email) values
  ('76000000-0000-0000-0000-000000000001', 'inbox-leader@example.test'),
  ('76000000-0000-0000-0000-000000000002', 'inbox-rider@example.test');
insert into public.rides (id, code, leader_user_id, origin_name, origin_lat, origin_lng, destination_name, destination_lat, destination_lng)
values ('76000000-0000-0000-0000-000000000003', 'INBXTEST', '76000000-0000-0000-0000-000000000001', 'Origin', 0, 0, 'Destination', 1, 1);
insert into public.ride_members (id, ride_id, user_id, display_name, role) values
  ('76000000-0000-0000-0000-000000000004', '76000000-0000-0000-0000-000000000003', '76000000-0000-0000-0000-000000000001', 'Leader', 'leader'),
  ('76000000-0000-0000-0000-000000000005', '76000000-0000-0000-0000-000000000003', '76000000-0000-0000-0000-000000000002', 'Rider', 'rider');

select has_function('private', 'send_to_active_ride_members', array['jsonb','text','uuid'], 'server-only recipient fanout exists');
select ok(not has_function_privilege('authenticated', 'private.send_to_active_ride_members(jsonb,text,uuid)', 'execute'), 'authenticated clients cannot execute server fanout');
select ok(not has_function_privilege('anon', 'private.send_to_active_ride_members(jsonb,text,uuid)', 'execute'), 'anonymous clients cannot execute server fanout');
select is((select count(*) from pg_policies where schemaname='realtime' and tablename='messages' and cmd in ('INSERT','ALL')), 0::bigint, 'no policy permits client publishing');

set local role authenticated;
select set_config('request.jwt.claim.sub', '76000000-0000-0000-0000-000000000002', true);
select set_config('realtime.topic', 'ride:76000000-0000-0000-0000-000000000003:member:76000000-0000-0000-0000-000000000005:live', true);
select throws_ok($$insert into realtime.messages(topic,extension,payload,event,private) values ('ride:76000000-0000-0000-0000-000000000003:member:76000000-0000-0000-0000-000000000005:live','broadcast','{}','position',true)$$, '42501', null, 'clients cannot publish raw broadcasts');
select ok(private.can_access_live_ride_topic('ride:76000000-0000-0000-0000-000000000003:member:76000000-0000-0000-0000-000000000005:live'), 'member can read only its own inbox');
select ok(not private.can_access_live_ride_topic('ride:76000000-0000-0000-0000-000000000003:member:76000000-0000-0000-0000-000000000004:live'), 'member cannot read another inbox');
select ok(not private.can_access_live_ride_topic('ride:76000000-0000-0000-0000-000000000003:live'), 'legacy shared topics cannot be joined');
reset role;

select lives_ok($$select private.send_to_active_ride_members('{"marker":"before"}'::jsonb, 'inbox_probe', '76000000-0000-0000-0000-000000000003')$$, 'server fans out to current members');
select is((select count(*) from realtime.messages where event='inbox_probe' and topic='ride:76000000-0000-0000-0000-000000000003:member:76000000-0000-0000-0000-000000000005:live'), 1::bigint, 'current rider receives fanout');

update public.ride_members set left_at=now() where id='76000000-0000-0000-0000-000000000005';
select lives_ok($$select private.send_to_active_ride_members('{"marker":"after"}'::jsonb, 'inbox_probe', '76000000-0000-0000-0000-000000000003')$$, 'server can publish after a member leaves');
select is((select count(*) from realtime.messages where event='inbox_probe' and topic='ride:76000000-0000-0000-0000-000000000003:member:76000000-0000-0000-0000-000000000005:live'), 1::bigint, 'departed inbox receives no further messages');
select is((select count(*) from realtime.messages where event='inbox_probe' and topic='ride:76000000-0000-0000-0000-000000000003:member:76000000-0000-0000-0000-000000000004:live'), 2::bigint, 'remaining member receives both messages');

delete from public.rides where id='76000000-0000-0000-0000-000000000003';
select is((select count(*) from realtime.messages where topic like 'ride:76000000-0000-0000-0000-000000000003:%'), 0::bigint, 'ride end removes stored inbox payload copies');

select * from finish();
rollback;