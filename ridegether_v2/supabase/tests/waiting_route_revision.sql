begin;
select no_plan();
insert into auth.users(id,email) values
  ('78000000-0000-0000-0000-000000000001','waiting-leader@example.test'),
  ('78000000-0000-0000-0000-000000000002','waiting-rider@example.test');
insert into public.rides(id,code,leader_user_id,origin_name,origin_lat,origin_lng,destination_name,destination_lat,destination_lng)
values('78000000-0000-0000-0000-000000000003','WAITEDIT','78000000-0000-0000-0000-000000000001','Origin',0,0,'Destination',1,1);
insert into public.ride_members(ride_id,user_id,display_name,role) values
  ('78000000-0000-0000-0000-000000000003','78000000-0000-0000-0000-000000000001','Leader','leader'),
  ('78000000-0000-0000-0000-000000000003','78000000-0000-0000-0000-000000000002','Rider','rider');
select public.ride_api_v2_select_route('78000000-0000-0000-0000-000000000003','78000000-0000-0000-0000-000000000001','initial','??',1000,600);

select has_function('public','ride_api_v2_select_route',array['uuid','uuid','text','text','integer','integer','jsonb','integer'],'waiting selection accepts an expected route revision');
select lives_ok($$select public.ride_api_v2_select_route('78000000-0000-0000-0000-000000000003','78000000-0000-0000-0000-000000000001','updated','??',1100,650,'[{"placeId":"fuel","name":"Fuel","lat":0.5,"lng":0.5}]'::jsonb,1)$$,'current revision can add a waiting-room stop');
select throws_ok($$select public.ride_api_v2_select_route('78000000-0000-0000-0000-000000000003','78000000-0000-0000-0000-000000000001','stale','??',1200,700,'[]'::jsonb,1)$$,'P0001','route_version_mismatch','stale confirmation cannot overwrite the waiting itinerary');
select throws_ok($$select public.ride_api_v2_select_route('78000000-0000-0000-0000-000000000003','78000000-0000-0000-0000-000000000002','foreign','??',1200,700,'[]'::jsonb,2)$$,'P0001','leader_only','a rider cannot edit the waiting itinerary');
select is((select count(*) from public.ride_routes where ride_id='78000000-0000-0000-0000-000000000003'),2::bigint,'stale retries do not create extra versions');
select is((select status from public.rides where id='78000000-0000-0000-0000-000000000003'),'waiting','editing does not start the ride');
select is((select destination_name from public.rides where id='78000000-0000-0000-0000-000000000003'),'Destination','final destination is retained');
select is((select count(*) from public.ride_members where ride_id='78000000-0000-0000-0000-000000000003'),2::bigint,'membership is retained');
select * from finish();
rollback;