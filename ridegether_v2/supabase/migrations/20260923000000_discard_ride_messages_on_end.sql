create or replace function public.ride_api_v2_end_ride(
  p_ride_id uuid,
  p_user_id uuid
)
returns setof public.rides
language plpgsql
security invoker
set search_path = ''
as $fn$
declare
  r public.rides;
begin
  select * into r
  from public.rides
  where id = p_ride_id
  for update;

  if not found then
    raise exception 'ride_not_found';
  end if;
  if p_user_id is null or r.leader_user_id is distinct from p_user_id then
    raise exception 'leader_only';
  end if;

  update public.rides
  set status = 'ended', ended_at = coalesce(ended_at, now())
  where id = r.id
  returning * into r;

  delete from public.ride_events
  where ride_id = r.id and type = 'talk';
  delete from public.last_locations where ride_id = r.id;
  delete from public.ride_access where ride_id = r.id;
  update public.ride_members
  set left_at = coalesce(left_at, now())
  where ride_id = r.id;

  return next r;
end $fn$;
