create extension if not exists pg_cron with schema pg_catalog;

grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;

create table if not exists private.ride_activity (
  ride_id uuid primary key references public.rides(id) on delete cascade,
  last_leader_activity_at timestamptz not null default clock_timestamp()
);

create index if not exists ride_activity_last_leader_activity_idx
  on private.ride_activity (last_leader_activity_at);

insert into private.ride_activity (ride_id, last_leader_activity_at)
select id, clock_timestamp()
from public.rides
where status = 'waiting'
on conflict (ride_id) do update
set last_leader_activity_at = excluded.last_leader_activity_at;

create or replace function private.touch_waiting_ride_activity_from_ride_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'waiting' then
    insert into private.ride_activity (ride_id, last_leader_activity_at)
    values (new.id, clock_timestamp())
    on conflict (ride_id) do update
    set last_leader_activity_at = excluded.last_leader_activity_at;
  end if;

  return new;
end;
$$;

revoke all on function private.touch_waiting_ride_activity_from_ride_write()
  from public, anon, authenticated;

drop trigger if exists rides_touch_waiting_activity on public.rides;

create trigger rides_touch_waiting_activity
after insert or update on public.rides
for each row
execute function private.touch_waiting_ride_activity_from_ride_write();

create or replace function private.touch_waiting_ride_activity_from_rate_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.action in ('state', 'route_options', 'select_route') then
    update private.ride_activity as activity
    set last_leader_activity_at = clock_timestamp()
    from public.rides as ride
    where activity.ride_id = ride.id
      and ride.id::text = new.scope_id
      and ride.status = 'waiting'
      and ride.leader_user_id is not null
      and new.subject = 'user:' || ride.leader_user_id::text;
  end if;

  return new;
end;
$$;

revoke all on function private.touch_waiting_ride_activity_from_rate_limit()
  from public, anon, authenticated;

drop trigger if exists rate_limit_touch_waiting_ride_activity
  on private.rate_limit_counters;

create trigger rate_limit_touch_waiting_ride_activity
after insert or update on private.rate_limit_counters
for each row
execute function private.touch_waiting_ride_activity_from_rate_limit();

create or replace function private.expire_abandoned_waiting_rides()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ride record;
  v_expired integer := 0;
begin
  for v_ride in
    select ride.id, ride.leader_user_id
    from public.rides as ride
    join private.ride_activity as activity
      on activity.ride_id = ride.id
    where ride.status = 'waiting'
      and ride.leader_user_id is not null
      and activity.last_leader_activity_at
            <= clock_timestamp() - interval '30 minutes'
    order by activity.last_leader_activity_at
    for update of ride skip locked
  loop
    begin
      perform public.ride_api_v2_end_ride(
        v_ride.id,
        v_ride.leader_user_id
      );
      v_expired := v_expired + 1;
    exception
      when others then
        raise warning 'Failed to auto-expire waiting ride %: %',
          v_ride.id, sqlerrm;
    end;
  end loop;

  return v_expired;
end;
$$;

revoke all on function private.expire_abandoned_waiting_rides()
  from public, anon, authenticated;

grant execute on function private.expire_abandoned_waiting_rides()
  to postgres, service_role;

do $$
declare
  v_job_id bigint;
begin
  select jobid
  into v_job_id
  from cron.job
  where jobname = 'expire-abandoned-waiting-rides'
  limit 1;

  if v_job_id is not null then
    perform cron.unschedule(v_job_id);
  end if;
end;
$$;

select cron.schedule(
  'expire-abandoned-waiting-rides',
  '*/5 * * * *',
  'select private.expire_abandoned_waiting_rides();'
);
