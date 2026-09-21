create table if not exists public.ride_event_acknowledgements (
  event_id uuid not null references public.ride_events(id) on delete cascade,
  member_id uuid not null references public.ride_members(id) on delete cascade,
  acknowledged_at timestamptz not null,
  created_at timestamptz not null default now(),
  primary key (event_id, member_id)
);

alter table public.ride_event_acknowledgements enable row level security;

revoke all on table public.ride_event_acknowledgements from anon, authenticated;
grant select, insert, update on table public.ride_event_acknowledgements
  to service_role;

create index if not exists ride_event_acknowledgements_member_idx
  on public.ride_event_acknowledgements (member_id, acknowledged_at desc);

create or replace function private.broadcast_ride_event_acknowledgement()
returns trigger language plpgsql security definer set search_path = '' as $function$
declare event_ride_id uuid;
begin
  select ride_id into event_ride_id
  from public.ride_events where id = new.event_id;
  perform realtime.send(
    jsonb_build_object(
      'eventId', new.event_id,
      'rideId', event_ride_id,
      'memberId', new.member_id,
      'acknowledgedAt', new.acknowledged_at
    ),
    'ride_event_acknowledgement',
    'ride:' || event_ride_id || ':live',
    true
  );
  return new;
end;
$function$;

revoke all on function private.broadcast_ride_event_acknowledgement()
  from public, anon, authenticated;
grant execute on function private.broadcast_ride_event_acknowledgement()
  to service_role;

drop trigger if exists ride_event_acknowledgement_broadcast
  on public.ride_event_acknowledgements;
create trigger ride_event_acknowledgement_broadcast
after insert or update on public.ride_event_acknowledgements
for each row execute function private.broadcast_ride_event_acknowledgement();
