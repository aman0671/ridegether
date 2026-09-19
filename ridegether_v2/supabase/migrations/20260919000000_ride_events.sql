alter table public.ride_events
  add column if not exists severity text,
  add column if not exists message text,
  add column if not exists status text,
  add column if not exists payload jsonb,
  add column if not exists updated_at timestamptz not null default now(),
  add column if not exists acknowledged_at timestamptz,
  add column if not exists acknowledged_by_member_id uuid references public.ride_members(id) on delete set null,
  add column if not exists resolved_by_member_id uuid references public.ride_members(id) on delete set null,
  add column if not exists latitude double precision,
  add column if not exists longitude double precision,
  add column if not exists accuracy_m double precision,
  add column if not exists route_progress_m double precision,
  add column if not exists route_version integer;

update public.ride_events
set
  severity = coalesce(
    severity,
    case when type = 'sos' then 'emergency' else 'info' end
  ),
  status = coalesce(
    status,
    case
      when resolved_at is not null then 'resolved'
      when acknowledged_at is not null then 'acknowledged'
      else 'open'
    end
  ),
  payload = coalesce(
    payload,
    case
      when type = 'sos' then jsonb_build_object('severity', 'urgent')
      when message is not null then jsonb_build_object(
        'text', message,
        'category', case when type = 'break' then 'break' else 'normal' end
      )
      else '{}'::jsonb
    end
  );

alter table public.ride_events
  alter column severity set default 'info',
  alter column severity set not null,
  alter column status set default 'open',
  alter column status set not null,
  alter column payload set default '{}'::jsonb,
  alter column payload set not null;

alter table public.ride_events
  drop constraint if exists ride_events_severity_check;
alter table public.ride_events
  add constraint ride_events_severity_check
  check (severity in ('info', 'warning', 'emergency'));

alter table public.ride_events
  drop constraint if exists ride_events_status_check;
alter table public.ride_events
  add constraint ride_events_status_check
  check (status in ('open', 'acknowledged', 'resolved'));

alter table public.ride_events
  drop constraint if exists ride_events_location_pair_check;
alter table public.ride_events
  add constraint ride_events_location_pair_check
  check ((latitude is null) = (longitude is null));

alter table public.ride_events
  drop constraint if exists ride_events_latitude_check;
alter table public.ride_events
  add constraint ride_events_latitude_check
  check (latitude is null or latitude between -90 and 90);

alter table public.ride_events
  drop constraint if exists ride_events_longitude_check;
alter table public.ride_events
  add constraint ride_events_longitude_check
  check (longitude is null or longitude between -180 and 180);

alter table public.ride_events
  drop constraint if exists ride_events_accuracy_check;
alter table public.ride_events
  add constraint ride_events_accuracy_check
  check (accuracy_m is null or accuracy_m >= 0);

create index if not exists ride_events_state_created_idx
  on public.ride_events (ride_id, status, created_at desc);

create unique index if not exists ride_events_one_open_sos_per_member_idx
  on public.ride_events (ride_id, member_id)
  where type = 'sos' and status <> 'resolved';

create or replace function private.broadcast_ride_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  perform realtime.send(
    jsonb_build_object(
      'id', new.id,
      'rideId', new.ride_id,
      'memberId', new.member_id,
      'type', new.type,
      'status', new.status,
      'payload', coalesce(new.payload, '{}'::jsonb),
      'latitude', new.latitude,
      'longitude', new.longitude,
      'accuracyM', new.accuracy_m,
      'routeProgressM', new.route_progress_m,
      'routeVersion', new.route_version,
      'createdAt', new.created_at,
      'updatedAt', new.updated_at,
      'acknowledgedAt', new.acknowledged_at,
      'acknowledgedByMemberId', new.acknowledged_by_member_id,
      'resolvedAt', new.resolved_at,
      'resolvedByMemberId', new.resolved_by_member_id
    ),
    'ride_event',
    'ride:' || new.ride_id::text || ':live',
    true
  );
  return null;
end;
$function$;

revoke all on function private.broadcast_ride_event() from public, anon, authenticated;
grant execute on function private.broadcast_ride_event() to service_role;

drop trigger if exists broadcast_ride_event on public.ride_events;
create trigger broadcast_ride_event
after insert or update on public.ride_events
for each row execute function private.broadcast_ride_event();
