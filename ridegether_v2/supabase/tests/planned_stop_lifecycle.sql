begin;
select no_plan();
insert into auth.users(id,email) values
  ('82000000-0000-0000-0000-000000000001','dwell-leader@example.test'),
  ('82000000-0000-0000-0000-000000000002','dwell-rider@example.test');
insert into public.rides(id,code,leader_user_id,origin_name,origin_lat,origin_lng,destination_name,destination_lat,destination_lng)
values('82000000-0000-0000-0000-000000000003','DWELL','82000000-0000-0000-0000-000000000001','Origin',0,0,'Destination',1,1);
insert into public.ride_members(ride_id,user_id,display_name,role) values
  ('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000001','Leader','leader'),
  ('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000002','Rider','rider');
select public.ride_api_v2_select_route('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000001','route','??',1000,600,
  '[{"placeId":"fuel","name":"Fuel","lat":0.5,"lng":0.5,"stopType":"planned_stop","category":"fuel","dwellS":300,"notes":"Meet at the entrance","etaS":900},{"placeId":"rest","name":"Rest","lat":0.6,"lng":0.6}]'::jsonb);
select is((select waypoints->0->>'etaS' from public.ride_routes where ride_id='82000000-0000-0000-0000-000000000003' and version=1),'900','bounded server ETA persists with the stop');
update public.rides set status='active',started_at=now() where code='DWELL';
select has_table('public','ride_stop_lifecycle','stop lifecycle is persisted separately from SOS and Regroup');
select public.ride_api_v2_update_route_progress('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000001',1,0,'arrive','82000000-0000-0000-0000-000000000005',repeat('a',64));
select throws_ok($$select public.ride_api_v2_update_route_progress('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000001',1,0,'resume','82000000-0000-0000-0000-000000000006',repeat('b',64))$$,'P0001','group_not_ready','planned wait cannot bypass missing riders');
select public.ride_api_v2_update_route_progress('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000002',1,0,'arrive','82000000-0000-0000-0000-000000000007',repeat('c',64));
select ok((public.ride_api_v2_get_route_progress('82000000-0000-0000-0000-000000000003',1)->>'minimumDepartureAt') is not null,'ready group receives authoritative departure time');
select throws_ok($$select public.ride_api_v2_update_route_progress('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000001',1,0,'resume','82000000-0000-0000-0000-000000000008',repeat('d',64))$$,'P0001','stop_dwell_not_complete','leader cannot resume before planned dwell completes');
select is(public.ride_api_v2_get_route_progress('82000000-0000-0000-0000-000000000003',1)->>'nextStopIndex','0','early resume rolls back the stop advancement');
select is((select count(*)::integer from public.ride_route_progress_operations where operation_id='82000000-0000-0000-0000-000000000008'),0,'early resume does not create a success journal');
update public.ride_waypoint_arrivals set arrived_at=clock_timestamp()-interval '301 seconds' where ride_id='82000000-0000-0000-0000-000000000003';
select lives_ok($$select public.ride_api_v2_update_route_progress('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000001',1,0,'resume','82000000-0000-0000-0000-000000000009',repeat('e',64))$$,'leader resumes after every rider and planned dwell');
select is(public.ride_api_v2_get_route_progress('82000000-0000-0000-0000-000000000003',1)->'stopStates'->0->>'status','completed','completed stop lifecycle persists');
select lives_ok($$select public.ride_api_v2_update_route_progress('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000001',1,0,'resume','82000000-0000-0000-0000-000000000009',repeat('e',64))$$,'successful resume replays after the stop advanced');
select is(public.ride_api_v2_get_route_progress('82000000-0000-0000-0000-000000000003',1)->>'nextStopIndex','1','resume replay advances only once');
select lives_ok($$select public.ride_api_v2_update_route_progress('82000000-0000-0000-0000-000000000003','82000000-0000-0000-0000-000000000001',1,1,'skip','82000000-0000-0000-0000-000000000010',repeat('f',64))$$,'leader can explicitly skip a stop');
select is(public.ride_api_v2_get_route_progress('82000000-0000-0000-0000-000000000003',1)->'stopStates'->1->>'status','skipped','skipped is distinct from completed');

insert into public.rides(id,code,leader_user_id,origin_name,origin_lat,origin_lng,destination_name,destination_lat,destination_lng)
values('82000000-0000-0000-0000-000000000011','META','82000000-0000-0000-0000-000000000001','Origin',0,0,'Destination',1,1);
insert into public.ride_members(ride_id,user_id,display_name,role) values('82000000-0000-0000-0000-000000000011','82000000-0000-0000-0000-000000000001','Leader','leader');
select throws_ok($$select public.ride_api_v2_select_route('82000000-0000-0000-0000-000000000011','82000000-0000-0000-0000-000000000001','bad','??',1000,600,'[{"placeId":"bad","name":"Bad","lat":0.5,"lng":0.5,"stopType":"regroup_point"}]'::jsonb)$$,'P0001','invalid_waypoints','Regroup cannot be stored as a planned stop');
select throws_ok($$select public.ride_api_v2_select_route('82000000-0000-0000-0000-000000000011','82000000-0000-0000-0000-000000000001','bad','??',1000,600,'[{"placeId":"bad","name":"Bad","lat":0.5,"lng":0.5,"dwellS":-1}]'::jsonb)$$,'P0001','invalid_waypoints','invalid dwell cannot be stored');
select throws_ok($$select public.ride_api_v2_select_route('82000000-0000-0000-0000-000000000011','82000000-0000-0000-0000-000000000001','bad','??',1000,600,'[{"placeId":"bad","name":"Bad","lat":0.5,"lng":0.5,"etaS":604801}]'::jsonb)$$,'P0001','invalid_waypoints','out-of-range ETA cannot be stored');
select throws_ok($$select public.ride_api_v2_select_route('82000000-0000-0000-0000-000000000011','82000000-0000-0000-0000-000000000001','bad','??',1000,600,'[{"placeId":"bad","name":"Bad","lat":0.5,"lng":0.5,"stopType":null}]'::jsonb)$$,'P0001','invalid_waypoints','explicit null stop type is rejected');
select throws_ok($$select public.ride_api_v2_select_route('82000000-0000-0000-0000-000000000011','82000000-0000-0000-0000-000000000001','bad','??',1000,600,'[{"placeId":"bad","name":"Bad","lat":0.5,"lng":0.5,"category":null}]'::jsonb)$$,'P0001','invalid_waypoints','explicit null category is rejected');
select public.ride_api_v2_select_route('82000000-0000-0000-0000-000000000011','82000000-0000-0000-0000-000000000001','route','??',1000,600,'[{"placeId":"fuel","name":"Fuel","lat":0.5,"lng":0.5}]'::jsonb);
select public.ride_api_v2_select_route('82000000-0000-0000-0000-000000000011','82000000-0000-0000-0000-000000000001','route-2','??',1000,600,'[]'::jsonb);
select is((select status from public.ride_stop_lifecycle where ride_id='82000000-0000-0000-0000-000000000011' and route_version=1 and stop_index=0),'cancelled','removing a stop cancels its prior version lifecycle');
delete from public.rides where id='82000000-0000-0000-0000-000000000003';
select is((select count(*)::integer from public.ride_stop_lifecycle where ride_id='82000000-0000-0000-0000-000000000003'),0,'ride deletion clears lifecycle history');
select * from finish();
rollback;