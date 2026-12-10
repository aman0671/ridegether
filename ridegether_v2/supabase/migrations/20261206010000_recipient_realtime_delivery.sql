create or replace function private.can_access_live_ride_topic(topic text)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select exists (
    select 1 from public.ride_members m
    join public.rides r on r.id = m.ride_id
    where m.user_id = (select auth.uid()) and m.left_at is null
      and r.status <> 'ended'
      and topic = 'ride:' || r.id::text || ':member:' || m.id::text || ':live'
  );
$function$;

drop policy if exists "ride member can send live broadcast" on realtime.messages;
drop policy if exists "ride member can receive live broadcast" on realtime.messages;
create policy "ride member can receive live broadcast" on realtime.messages
for select to authenticated using (
  extension = 'broadcast'
  and topic = (select realtime.topic())
  and private.can_access_live_ride_topic((select realtime.topic()))
);

create or replace function private.send_to_active_ride_members(payload jsonb, event_name text, target_ride_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare recipient record;
begin
  for recipient in
    select m.id from public.ride_members m
    join public.rides r on r.id = m.ride_id
    where m.ride_id = target_ride_id and m.left_at is null and r.status <> 'ended'
  loop
    perform realtime.send(payload, event_name,
      'ride:' || target_ride_id::text || ':member:' || recipient.id::text || ':live', true);
  end loop;
end;
$function$;
revoke all on function private.send_to_active_ride_members(jsonb,text,uuid) from public, anon, authenticated;
grant execute on function private.send_to_active_ride_members(jsonb,text,uuid) to service_role;

create or replace function private.broadcast_ride_location()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  perform private.send_to_active_ride_members(jsonb_build_object(
    'memberId', new.member_id, 'latitude', new.latitude, 'longitude', new.longitude,
    'speedMps', new.speed_mps, 'headingDeg', new.heading_deg, 'accuracyM', new.accuracy_m,
    'routeProgressM', new.route_progress_m, 'navigationState', new.navigation_state,
    'routeVersion', new.route_version, 'recordedAt', new.recorded_at
  ), 'position', new.ride_id);
  return new;
end;
$function$;
revoke all on function private.broadcast_ride_location() from public, anon, authenticated;
grant execute on function private.broadcast_ride_location() to service_role;
drop trigger if exists broadcast_ride_location on public.last_locations;
create trigger broadcast_ride_location after insert or update on public.last_locations
for each row execute function private.broadcast_ride_location();

create or replace function private.broadcast_ride_event()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  perform private.send_to_active_ride_members(jsonb_build_object(
    'id', new.id, 'rideId', new.ride_id, 'memberId', new.member_id,
    'type', new.type, 'status', new.status, 'payload', coalesce(new.payload, '{}'::jsonb),
    'latitude', new.latitude, 'longitude', new.longitude, 'accuracyM', new.accuracy_m,
    'routeProgressM', new.route_progress_m, 'routeVersion', new.route_version,
    'createdAt', new.created_at, 'updatedAt', new.updated_at,
    'acknowledgedAt', new.acknowledged_at, 'acknowledgedByMemberId', new.acknowledged_by_member_id,
    'resolvedAt', new.resolved_at, 'resolvedByMemberId', new.resolved_by_member_id
  ), 'ride_event', new.ride_id);
  return null;
end;
$function$;

create or replace function private.cleanup_ride_inboxes()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  delete from realtime.messages where topic like 'ride:' || old.id::text || ':%';
  return old;
end;
$function$;
revoke all on function private.cleanup_ride_inboxes() from public, anon, authenticated;
grant execute on function private.cleanup_ride_inboxes() to service_role;
drop trigger if exists cleanup_ride_inboxes_after_delete on public.rides;
create trigger cleanup_ride_inboxes_after_delete after delete on public.rides
for each row execute function private.cleanup_ride_inboxes();

create or replace function private.broadcast_ride_event_acknowledgement()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare event_ride_id uuid;
begin
  select ride_id into event_ride_id from public.ride_events where id = new.event_id;
  perform private.send_to_active_ride_members(jsonb_build_object(
    'eventId', new.event_id, 'rideId', event_ride_id,
    'memberId', new.member_id, 'acknowledgedAt', new.acknowledged_at
  ), 'ride_event_acknowledgement', event_ride_id);
  return new;
end;
$function$;

create or replace function private.broadcast_membership_change()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare event_name text;
begin
  if tg_op = 'INSERT' then
    event_name := 'member_joined';
  elsif old.left_at is null and new.left_at is not null then
    event_name := 'member_left';
  elsif old.left_at is not null and new.left_at is null then
    event_name := 'member_joined';
  else
    return null;
  end if;
  perform private.send_to_active_ride_members(
    jsonb_build_object('rideId', new.ride_id), event_name, new.ride_id);
  return null;
end;
$function$;