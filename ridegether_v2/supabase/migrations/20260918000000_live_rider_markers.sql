alter table public.ride_members
  add column if not exists avatar_path text;

alter table public.last_locations
  add column if not exists route_progress_m double precision,
  add column if not exists navigation_state text,
  add column if not exists route_version integer;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ride-avatars', 'ride-avatars', false, 2097152, array['image/jpeg','image/png'])
on conflict (id) do update set
  public = false,
  file_size_limit = 2097152,
  allowed_mime_types = array['image/jpeg','image/png'];

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated, service_role;

create or replace function private.can_read_ride_avatar(owner_id text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select
    (select auth.uid())::text = owner_id
    or exists (
      select 1
      from public.ride_access as viewer_access
      join public.ride_access as owner_access
        on owner_access.ride_id = viewer_access.ride_id
      join public.rides as ride
        on ride.id = viewer_access.ride_id
      where viewer_access.user_id = (select auth.uid())
        and owner_access.user_id::text = owner_id
        and ride.status <> 'ended'
    );
$function$;

revoke all on function private.can_read_ride_avatar(text) from public, anon;
grant execute on function private.can_read_ride_avatar(text) to authenticated, service_role;

create or replace function private.can_access_live_ride_topic(topic text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.ride_access
    join public.rides
      on public.rides.id = public.ride_access.ride_id
    where public.ride_access.user_id = (select auth.uid())
      and public.rides.status <> 'ended'
      and topic = 'ride:' || public.ride_access.ride_id::text || ':live'
  );
$function$;

revoke all on function private.can_access_live_ride_topic(text) from public, anon;
grant execute on function private.can_access_live_ride_topic(text) to authenticated, service_role;

drop policy if exists "ride avatar owner select" on storage.objects;
create policy "ride avatar owner select"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'ride-avatars'
  and owner_id = (select auth.uid())::text
  and name = (select auth.uid())::text || '/avatar.jpg'
);

drop policy if exists "ride avatar shared select" on storage.objects;
create policy "ride avatar shared select"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'ride-avatars'
  and name = owner_id || '/avatar.jpg'
  and private.can_read_ride_avatar(owner_id)
);

drop policy if exists "ride avatar owner insert" on storage.objects;
create policy "ride avatar owner insert"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'ride-avatars'
  and owner_id = (select auth.uid())::text
  and name = (select auth.uid())::text || '/avatar.jpg'
);

drop policy if exists "ride avatar owner update" on storage.objects;
create policy "ride avatar owner update"
on storage.objects
for update
to authenticated
using (
  bucket_id = 'ride-avatars'
  and owner_id = (select auth.uid())::text
  and name = (select auth.uid())::text || '/avatar.jpg'
)
with check (
  bucket_id = 'ride-avatars'
  and owner_id = (select auth.uid())::text
  and name = (select auth.uid())::text || '/avatar.jpg'
);

drop policy if exists "ride avatar owner delete" on storage.objects;
create policy "ride avatar owner delete"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'ride-avatars'
  and owner_id = (select auth.uid())::text
  and name = (select auth.uid())::text || '/avatar.jpg'
);

drop policy if exists "ride member can receive live broadcast" on realtime.messages;
create policy "ride member can receive live broadcast"
on realtime.messages
for select
to authenticated
using (
  realtime.messages.extension = 'broadcast'
  and private.can_access_live_ride_topic((select realtime.topic()))
);

drop policy if exists "ride member can send live broadcast" on realtime.messages;
create policy "ride member can send live broadcast"
on realtime.messages
for insert
to authenticated
with check (
  realtime.messages.extension = 'broadcast'
  and private.can_access_live_ride_topic((select realtime.topic()))
);
