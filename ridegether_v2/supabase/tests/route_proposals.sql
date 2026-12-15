begin;
select no_plan();

insert into auth.users(id,email) values
  ('80000000-0000-0000-0000-000000000001','proposal-leader@example.test'),
  ('80000000-0000-0000-0000-000000000002','proposal-rider@example.test'),
  ('80000000-0000-0000-0000-000000000003','proposal-outsider@example.test');
insert into public.rides(id,code,leader_user_id,origin_name,origin_lat,origin_lng,destination_name,destination_lat,destination_lng)
values('80000000-0000-0000-0000-000000000004','PROPOSAL','80000000-0000-0000-0000-000000000001','Origin',0,0,'Destination',1,1);
insert into public.ride_members(ride_id,user_id,display_name,role) values
  ('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001','Leader','leader'),
  ('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','Rider','rider');
select public.ride_api_v2_select_route('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001','initial','??',1000,600);
update public.rides set status='active',started_at=now() where id='80000000-0000-0000-0000-000000000004';

select has_function('public','ride_api_v2_propose_route',array['uuid','uuid','uuid','integer','text','jsonb'],'proposal RPC exists');
select has_function('public','ride_api_v2_propose_route_with_stop_plan',array['uuid','uuid','uuid','integer','text','jsonb','jsonb'],'typed proposal RPC exists');
select lives_ok($$select public.ride_api_v2_propose_route('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000005',1,'destination','{"placeId":"new-place","name":"New destination","lat":2,"lng":2}')$$,'member can propose without replacing the route');
select lives_ok($$select public.ride_api_v2_propose_route('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000005',1,'destination','{"placeId":"new-place","name":"New destination","lat":2,"lng":2}')$$,'exact submission replay is safe');
select is((select count(*) from public.ride_route_proposals),1::bigint,'submission replay creates one proposal');
select is((select active_route_version from public.rides where code='PROPOSAL'),1,'pending proposal preserves the canonical route');
select throws_ok($$select public.ride_api_v2_propose_route('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000003','80000000-0000-0000-0000-000000000006',1,'destination','{"placeId":"new-place","name":"New destination","lat":2,"lng":2}')$$,'P0001','not_a_member','outsider cannot propose');
select throws_ok($$select public.ride_api_v2_approve_route_proposal('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000005',repeat('a',64),'{}')$$,'P0001','leader_only','requester cannot approve as a member');

create function pg_temp.approve_proposal(target text default 'new-place') returns jsonb language plpgsql as $$
begin
  return public.ride_api_v2_approve_route_proposal(
    '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000005',repeat('a',64),
    jsonb_build_object('routeToken','verified','encodedPolyline','??','distanceM',1200,'durationS',650,'originLat',0,'originLng',0,'destinationPlaceId',target,'destinationName','New destination','destinationLat',2,'destinationLng',2,'waypoints','[]'::jsonb));
end $$;
select throws_ok($$select pg_temp.approve_proposal('changed-target')$$,'P0001','proposal_payload_mismatch','approval cannot change the proposed destination');
select lives_ok($$select pg_temp.approve_proposal()$$,'leader approval applies the proposed route');
select lives_ok($$select pg_temp.approve_proposal()$$,'same approval replay is safe');
select is((select count(*) from public.ride_routes where ride_id='80000000-0000-0000-0000-000000000004'),2::bigint,'approval creates exactly one route version');
select is((select status from public.ride_route_proposals where id='80000000-0000-0000-0000-000000000005'),'approved','approval state persists');
select is((select destination_name from public.rides where code='PROPOSAL'),'New destination','approved destination propagates');
select is((select count(*) from public.ride_members where ride_id='80000000-0000-0000-0000-000000000004'),2::bigint,'approval preserves membership');

select lives_ok($$select public.ride_api_v2_propose_route_with_stop_plan('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000009',2,'along_route_stop','{"placeId":"fuel-stop","name":"Fuel stop","lat":1.5,"lng":1.5}','{"category":"fuel","dwellS":300,"notes":"Pump 2"}')$$,'member can propose a typed Along Route stop');
select is((select place->>'dwellS' from public.ride_route_proposals where id='80000000-0000-0000-0000-000000000009'),'300','proposal persists dwell metadata');
select lives_ok($$select public.ride_api_v2_propose_route_with_stop_plan('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000009',2,'along_route_stop','{"placeId":"fuel-stop","name":"Fuel stop","lat":1.5,"lng":1.5}','{"category":"fuel","dwellS":300,"notes":"Pump 2"}')$$,'typed proposal exact retry is safe');
select throws_ok($$select public.ride_api_v2_propose_route_with_stop_plan('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000009',2,'along_route_stop','{"placeId":"fuel-stop","name":"Fuel stop","lat":1.5,"lng":1.5}','{"category":"rest","dwellS":0,"notes":""}')$$,'P0001','operation_id_conflict','typed proposal retry cannot change the plan');
select throws_ok($$select public.ride_api_v2_propose_route_with_stop_plan('80000000-0000-0000-0000-000000000010','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000011',2,'along_route_stop','{"placeId":"fuel-stop","name":"Fuel stop","lat":1.5,"lng":1.5}','{"category":"sos","dwellS":0,"notes":""}')$$,'P0001','invalid_proposal','invalid planned-stop category is rejected');
select throws_ok($$select public.ride_api_v2_propose_route_with_stop_plan('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000012',2,'destination','{"placeId":"other","name":"Other","lat":2,"lng":2}','{"category":"fuel","dwellS":300,"notes":"Pump 2"}')$$,'P0001','invalid_proposal','destination request cannot carry stop metadata');
create function pg_temp.approve_stop(expected jsonb default '0'::jsonb) returns jsonb language sql as $$
  select public.ride_api_v2_approve_route_proposal_with_stop_etas(
    '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000009',repeat('c',64),
    jsonb_build_object('routeToken','verified-stop','encodedPolyline','??','distanceM',1300,'durationS',700,'originLat',0,'originLng',0,'destinationPlaceId','new-place','destinationName','New destination','destinationLat',2,'destinationLng',2,
      'waypoints',jsonb_build_array(jsonb_build_object('placeId','fuel-stop','name','Fuel stop','lat',1.5,'lng',1.5,'category','fuel','dwellS',300,'notes','Pump 2')))
      || case when expected is null then '{}'::jsonb else jsonb_build_object('expectedStopIndex',expected) end,
    '[900]'::jsonb
  );
$$;
select throws_ok($$select pg_temp.approve_stop(null)$$,'P0001','stop_progress_changed','adding a proposed stop requires progress evidence');
select throws_ok($$select pg_temp.approve_stop('"0"'::jsonb)$$,'P0001','stop_progress_changed','proposal approval rejects invalid progress evidence');
select lives_ok($$select pg_temp.approve_stop()$$,'leader approval applies metadata-bearing route version');
select is((select waypoints->0->>'stopType' from public.ride_routes where ride_id='80000000-0000-0000-0000-000000000004' and version=3),'along_route_stop','approved proposal remains distinctly typed');
select is((select waypoints->0->>'dwellS' from public.ride_routes where ride_id='80000000-0000-0000-0000-000000000004' and version=3),'300','approved route retains dwell metadata');
select is((select waypoints->0->>'etaS' from public.ride_routes where ride_id='80000000-0000-0000-0000-000000000004' and version=3),'900','approved route retains verified stop ETA');

select public.ride_api_v2_propose_route('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000007',3,'destination','{"placeId":"another","name":"Another destination","lat":3,"lng":3}');
select public.ride_api_v2_resolve_route_proposal('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000007','reject');
select is((select status from public.ride_route_proposals where id='80000000-0000-0000-0000-000000000007'),'rejected','leader can reject without replacing the route');
select public.ride_api_v2_propose_route('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002','80000000-0000-0000-0000-000000000008',3,'destination','{"placeId":"expired","name":"Expired destination","lat":3,"lng":3}');
update public.ride_route_proposals set expires_at=clock_timestamp()-interval '1 second' where id='80000000-0000-0000-0000-000000000008';
select is((public.ride_api_v2_approve_route_proposal('80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000008',repeat('b',64),'{}')->>'error'),'proposal_expired','expired proposals cannot apply');
select is((select active_route_version from public.rides where code='PROPOSAL'),3,'reject and expiry preserve the current version');

do $$
begin
  perform public.ride_api_v2_propose_route(
    '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002',
    '80000000-0000-0000-0000-000000000013',3,'destination',
    '{"placeId":"waiting-destination","name":"Waiting destination","lat":4,"lng":4}'
  );
  perform public.ride_api_v2_update_route_progress(
    '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001',
    3,0,'arrive','80000000-0000-0000-0000-000000000014',repeat('d',64)
  );
end $$;

select is((select status from public.ride_route_progress where ride_id='80000000-0000-0000-0000-000000000004'),
  'waiting','arrival changes progress to waiting without changing the stop index');

select throws_ok($$select public.ride_api_v2_approve_route_proposal_with_stop_etas(
  '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002',
  '80000000-0000-0000-0000-000000000013',repeat('e',64),
  jsonb_build_object('expectedStopIndex',0,'waypoints',(select waypoints from public.ride_routes
    where ride_id='80000000-0000-0000-0000-000000000004' and version=3)), '[900]'::jsonb
)$$,'P0001','leader_only','approval authorization precedes the waiting guard');

select throws_ok($$select public.ride_api_v2_approve_route_proposal_with_stop_etas(
  '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001',
  '80000000-0000-0000-0000-000000000013',repeat('e',64),
  jsonb_build_object('routeToken','waiting-preview','encodedPolyline','??','distanceM',1300,'durationS',700,
    'originLat',0,'originLng',0,'destinationPlaceId','waiting-destination','destinationName','Waiting destination',
    'destinationLat',4,'destinationLng',4,'expectedStopIndex',0,'waypoints',(select waypoints from public.ride_routes
      where ride_id='80000000-0000-0000-0000-000000000004' and version=3)),
  '[900]'::jsonb
)$$,'P0001','stop_waiting','a proposal preview made before arrival cannot discard waiting state');

select is((select status from public.ride_route_progress where ride_id='80000000-0000-0000-0000-000000000004'),
  'waiting','stale proposal approval preserves waiting state');

select lives_ok($$select pg_temp.approve_stop(null)$$,'successful proposal approval replays while the current stop is waiting');
select throws_ok($$select public.ride_api_v2_approve_route_proposal(
  '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001',
  '80000000-0000-0000-0000-000000000009',repeat('f',64),'{}'
)$$,'P0001','operation_id_conflict','proposal replay still checks its request hash');

select public.ride_api_v2_update_route_progress(
  '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001',
  3,0,'skip','80000000-0000-0000-0000-000000000015',repeat('f',64)
);
select throws_ok($$select public.ride_api_v2_approve_route_proposal_with_stop_etas(
  '80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000001',
  '80000000-0000-0000-0000-000000000013',repeat('e',64),
  jsonb_build_object('routeToken','waiting-preview','encodedPolyline','??','distanceM',1300,'durationS',700,
    'originLat',0,'originLng',0,'destinationPlaceId','waiting-destination','destinationName','Waiting destination',
    'destinationLat',4,'destinationLng',4,'expectedStopIndex',0,'waypoints',(select waypoints from public.ride_routes
      where ride_id='80000000-0000-0000-0000-000000000004' and version=3)), '[900]'::jsonb
)$$,'P0001','stop_progress_changed','stale proposal evidence is rejected before payload comparison');
select is((select status from public.ride_route_proposals where id='80000000-0000-0000-0000-000000000013'),
  'pending','failed approvals leave the proposal pending');

delete from public.rides where code='PROPOSAL';
select is((select count(*) from public.ride_route_proposals),0::bigint,'ride end removes proposal state');
select * from finish();
rollback;