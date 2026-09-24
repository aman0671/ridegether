-- Phase 5 (minimal slice): Realtime member_joined / member_left notifications,
-- reusing the existing private `ride:<rideId>:live` broadcast channel and its
-- existing RLS policies (topic-scoped, so no new policy is needed). Event
-- identity is entirely server-authoritative: the trigger only fires from real
-- `ride_members` writes made by the `ride_api_v2_join`/`ride_api_v2_leave_ride`/
-- `ride_api_v2_end_ride` RPCs, never from client input.

create or replace function private.broadcast_membership_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_event text;
begin
  if tg_op = 'INSERT' then
    v_event := 'member_joined';
  elsif old.left_at is null and new.left_at is not null then
    v_event := 'member_left';
  elsif old.left_at is not null and new.left_at is null then
    v_event := 'member_joined';
  else
    -- Not a membership transition (e.g. display_name/avatar/role update only).
    return null;
  end if;

  perform realtime.send(
    jsonb_build_object('rideId', new.ride_id),
    v_event,
    'ride:' || new.ride_id::text || ':live',
    true
  );
  return null;
end;
$function$;

revoke all on function private.broadcast_membership_change() from public, anon, authenticated;
grant execute on function private.broadcast_membership_change() to service_role;

drop trigger if exists broadcast_membership_change on public.ride_members;
create trigger broadcast_membership_change
after insert or update on public.ride_members
for each row execute function private.broadcast_membership_change();
