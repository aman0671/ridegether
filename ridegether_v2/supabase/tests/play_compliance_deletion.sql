begin;

select plan(43);

insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'leader@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'guest@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'linked@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'other-leader@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', '00000000-0000-0000-0000-000000000005', 'authenticated', 'authenticated', 'remaining-guest@example.test', 'not-used', now(), '{}'::jsonb, '{}'::jsonb, now(), now());

insert into public.rides (
  id, code, leader_user_id, status, origin_name, origin_lat, origin_lng,
  destination_name, destination_lat, destination_lng, travel_mode,
  active_route_version
)
values
  ('00000000-0000-0000-0000-000000000101', 'DELETE-1', '00000000-0000-0000-0000-000000000001', 'active', 'Origin A', 10, 20, 'Destination A', 11, 21, 'TWO_WHEELER', 1),
  ('00000000-0000-0000-0000-000000000102', 'DELETE-2', '00000000-0000-0000-0000-000000000004', 'active', 'Origin B', 12, 22, 'Destination B', 13, 23, 'TWO_WHEELER', null);

insert into public.ride_members (
  id, ride_id, user_id, display_name, role, avatar_path
)
values
  ('00000000-0000-0000-0000-000000000201', '00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000001', 'Leader', 'leader', '00000000-0000-0000-0000-000000000001/avatar.jpg'),
  ('00000000-0000-0000-0000-000000000202', '00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000002', 'Guest', 'rider', '00000000-0000-0000-0000-000000000002/avatar.jpg'),
  ('00000000-0000-0000-0000-000000000203', '00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000003', 'Linked', 'rider', '00000000-0000-0000-0000-000000000003/avatar.jpg'),
  ('00000000-0000-0000-0000-000000000204', '00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000004', 'Other leader', 'leader', null),
  ('00000000-0000-0000-0000-000000000205', '00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000002', 'Guest', 'rider', '00000000-0000-0000-0000-000000000002/avatar.jpg'),
  ('00000000-0000-0000-0000-000000000206', '00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000005', 'Remaining guest', 'rider', '00000000-0000-0000-0000-000000000005/avatar.jpg');

insert into public.ride_access (ride_id, user_id, member_id)
values
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000201'),
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000202'),
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000203'),
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000204'),
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000205'),
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000206');

insert into public.last_locations (
  ride_id, member_id, latitude, longitude, recorded_at
)
values (
  '00000000-0000-0000-0000-000000000101',
  '00000000-0000-0000-0000-000000000202',
  10.5,
  20.5,
  now()
);

insert into public.ride_routes (
  id, ride_id, version, route_token, encoded_polyline, distance_m, duration_s,
  origin_name, origin_lat, origin_lng, destination_name, destination_lat,
  destination_lng, travel_mode, created_by
)
values (
  '00000000-0000-0000-0000-000000000301',
  '00000000-0000-0000-0000-000000000101',
  1,
  'route-token',
  'encoded-route',
  1000,
  600,
  'Origin A',
  10,
  20,
  'Destination A',
  11,
  21,
  'TWO_WHEELER',
  '00000000-0000-0000-0000-000000000001'
);

insert into public.ride_events (
  id, ride_id, member_id, type, status, payload
)
values (
  '00000000-0000-0000-0000-000000000401',
  '00000000-0000-0000-0000-000000000101',
  '00000000-0000-0000-0000-000000000202',
  'talk',
  'open',
  '{"text":"rejoin me"}'::jsonb
);

insert into public.ride_event_acknowledgements (
  event_id, member_id, acknowledged_at
)
values (
  '00000000-0000-0000-0000-000000000401',
  '00000000-0000-0000-0000-000000000203',
  now()
);

insert into private.sos_route_summary_cache (
  event_id, member_id, summary, calculated_at
)
values (
  '00000000-0000-0000-0000-000000000401',
  '00000000-0000-0000-0000-000000000203',
  '{}'::jsonb,
  now()
);

insert into private.rate_limit_counters (
  subject, action, scope_id, window_seconds, window_start, count
)
values (
  'user:00000000-0000-0000-0000-000000000002',
  'location',
  '00000000-0000-0000-0000-000000000101',
  60,
  now(),
  1
);

insert into public.user_entitlements (user_id)
values ('00000000-0000-0000-0000-000000000004');

select lives_ok(
  $$select public.ride_api_v2_leave_ride(
      '00000000-0000-0000-0000-000000000101',
      '00000000-0000-0000-0000-000000000002'
    )$$,
  'a rider can leave an active ride'
);

select is(
  (select count(*) from public.ride_members
   where ride_id = '00000000-0000-0000-0000-000000000101'
     and user_id = '00000000-0000-0000-0000-000000000002'),
  1::bigint,
  'leave preserves one membership row'
);

select ok(
  (select left_at is not null from public.ride_members
   where id = '00000000-0000-0000-0000-000000000202'),
  'leave marks the membership inactive'
);

select is(
  (select count(*) from public.ride_access
   where ride_id = '00000000-0000-0000-0000-000000000101'
     and user_id = '00000000-0000-0000-0000-000000000002'),
  0::bigint,
  'leave removes active access'
);

select is(
  (select count(*) from public.last_locations
   where ride_id = '00000000-0000-0000-0000-000000000101'
     and member_id = '00000000-0000-0000-0000-000000000202'),
  0::bigint,
  'leave removes the stale latest location'
);

select is(
  (select count(*) from public.ride_events
   where id = '00000000-0000-0000-0000-000000000401'),
  1::bigint,
  'leave preserves active-ride history'
);

select is(
  (select id from public.ride_api_v2_join(
    '00000000-0000-0000-0000-000000000101',
    '00000000-0000-0000-0000-000000000002',
    'Guest returns'
  )),
  '00000000-0000-0000-0000-000000000202'::uuid,
  'rejoin returns the original membership id'
);

select is(
  (select left_at is null from public.ride_members
   where id = '00000000-0000-0000-0000-000000000202'),
  true,
  'rejoin reactivates the existing membership'
);

select is(
  (select count(*) from public.ride_access
   where ride_id = '00000000-0000-0000-0000-000000000101'
     and user_id = '00000000-0000-0000-0000-000000000002'),
  1::bigint,
  'rejoin restores active access'
);

select is(
  (select count(*) from public.ride_events
   where id = '00000000-0000-0000-0000-000000000401'),
  1::bigint,
  'rejoin retains active-ride history'
);

select throws_ok(
  $$select public.ride_api_v2_end_ride(
      '00000000-0000-0000-0000-000000000101',
      '00000000-0000-0000-0000-000000000002'
    )$$,
  'P0001',
  'leader_only',
  'a non-leader cannot end the ride'
);

create temporary table ended_result as
select public.ride_api_v2_end_ride(
  '00000000-0000-0000-0000-000000000101',
  '00000000-0000-0000-0000-000000000001'
) as payload;

select is(
  (select payload->'ride'->>'status' from ended_result),
  'ended',
  'end returns the captured ride in ended state'
);

select is(
  jsonb_array_length((select payload->'cleanupUserIds' from ended_result)),
  3,
  'end returns all former member user ids for cleanup'
);

select is((select count(*) from public.rides where id = '00000000-0000-0000-0000-000000000101'), 0::bigint, 'end deletes the ride');
select is((select count(*) from public.ride_members where ride_id = '00000000-0000-0000-0000-000000000101'), 0::bigint, 'end deletes members');
select is((select count(*) from public.ride_access where ride_id = '00000000-0000-0000-0000-000000000101'), 0::bigint, 'end deletes access rows');
select is((select count(*) from public.last_locations where ride_id = '00000000-0000-0000-0000-000000000101'), 0::bigint, 'end deletes locations');
select is((select count(*) from public.ride_routes where ride_id = '00000000-0000-0000-0000-000000000101'), 0::bigint, 'end deletes routes');
select is((select count(*) from public.ride_events where ride_id = '00000000-0000-0000-0000-000000000101'), 0::bigint, 'end deletes events');
select is((select count(*) from public.ride_event_acknowledgements where event_id = '00000000-0000-0000-0000-000000000401'), 0::bigint, 'end deletes acknowledgements');
select is((select count(*) from private.sos_route_summary_cache where event_id = '00000000-0000-0000-0000-000000000401'), 0::bigint, 'end deletes SOS route cache rows');
select is((select count(*) from private.rate_limit_counters where scope_id = '00000000-0000-0000-0000-000000000101'), 0::bigint, 'end deletes ride-scoped rate-limit rows');

select is(
  (select count(*) from private.pending_identity_cleanup
   where user_id in (
     '00000000-0000-0000-0000-000000000001',
     '00000000-0000-0000-0000-000000000002',
     '00000000-0000-0000-0000-000000000003'
   )),
  3::bigint,
  'end queues every former member for identity classification'
);

select is(
  public.ride_api_v2_has_active_membership('00000000-0000-0000-0000-000000000002'),
  true,
  'cleanup cannot delete a guest still referenced by another active ride'
);

select is(
  public.ride_api_v2_prepare_account_deletion(
    '00000000-0000-0000-0000-000000000002',
    false
  )->>'status',
  'prepared',
  'a rider can prepare deliberate account deletion'
);

select is((select count(*) from public.rides where id = '00000000-0000-0000-0000-000000000102'), 1::bigint, 'rider account deletion does not end another leader ride');
select is((select count(*) from public.ride_members where ride_id = '00000000-0000-0000-0000-000000000102' and user_id = '00000000-0000-0000-0000-000000000002'), 0::bigint, 'rider account deletion removes active membership');
select is((select delete_linked_account from private.pending_identity_cleanup where user_id = '00000000-0000-0000-0000-000000000002'), true, 'deliberate deletion allows linked account removal');

select throws_ok(
  $$select public.ride_api_v2_prepare_account_deletion(
      '00000000-0000-0000-0000-000000000004',
      false
    )$$,
  'P0001',
  'leader_must_end_before_account_delete',
  'an active leader must explicitly combine end ride and account deletion'
);

create temporary table prepared_leader_deletion as
select public.ride_api_v2_prepare_account_deletion(
  '00000000-0000-0000-0000-000000000004',
  true
) as result;

select is(
  (select result->>'status' from prepared_leader_deletion),
  'prepared',
  'a confirmed leader deletion prepares successfully'
);

select is(
  (select count(*)
   from prepared_leader_deletion,
     jsonb_array_elements_text(result->'cleanupUserIds') as cleanup(user_id)
   where cleanup.user_id in (
     '00000000-0000-0000-0000-000000000004',
     '00000000-0000-0000-0000-000000000005'
   )),
  2::bigint,
  'combined leader deletion returns every ended-ride cleanup identity'
);

select is((select count(*) from public.rides where id = '00000000-0000-0000-0000-000000000102'), 0::bigint, 'confirmed leader deletion ends and deletes the led ride');
select is((select count(*) from public.user_entitlements where user_id = '00000000-0000-0000-0000-000000000004'), 0::bigint, 'account deletion removes personal entitlement data');
select is((select delete_linked_account from private.pending_identity_cleanup where user_id = '00000000-0000-0000-0000-000000000004'), true, 'leader account deletion queues linked account removal');

select lives_ok(
  $$select public.ride_api_v2_prepare_account_deletion(
      '00000000-0000-0000-0000-000000000004',
      true
    )$$,
  'repeated account deletion preparation is idempotent'
);

select is((select count(*) from private.pending_identity_cleanup where user_id = '00000000-0000-0000-0000-000000000004'), 1::bigint, 'idempotent preparation keeps one cleanup row');

select is(
  (select count(*)
   from public.ride_api_v2_get_pending_identity_cleanup(
     array['00000000-0000-0000-0000-000000000004']::uuid[]
   )),
  1::bigint,
  'the service cleanup reader returns the requested pending identity'
);

select lives_ok(
  $$select public.ride_api_v2_record_identity_cleanup_failure(
      '00000000-0000-0000-0000-000000000004',
      'StorageError'
    )$$,
  'a redacted cleanup failure can be recorded'
);

select is(
  (select attempts from private.pending_identity_cleanup
   where user_id = '00000000-0000-0000-0000-000000000004'),
  1,
  'recording a cleanup failure increments attempts'
);

select is(
  (select last_error from private.pending_identity_cleanup
   where user_id = '00000000-0000-0000-0000-000000000004'),
  'StorageError',
  'recording a cleanup failure stores only the supplied error class'
);

select lives_ok(
  $$select public.ride_api_v2_finish_identity_cleanup(
      '00000000-0000-0000-0000-000000000004'
    )$$,
  'cleanup completion can be recorded idempotently'
);

select is((select count(*) from private.pending_identity_cleanup where user_id = '00000000-0000-0000-0000-000000000004'), 0::bigint, 'cleanup completion removes the pending row');
select is(public.ride_api_v2_has_active_membership('00000000-0000-0000-0000-000000000002'), false, 'deleted ride memberships no longer block identity cleanup');

select * from finish();
rollback;
