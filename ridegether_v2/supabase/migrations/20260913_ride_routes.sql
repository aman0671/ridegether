create table if not exists public.ride_routes (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  version integer not null check (version > 0),
  route_token text not null,
  encoded_polyline text not null,
  distance_m integer not null check (distance_m > 0),
  duration_s integer not null check (duration_s > 0),
  origin_place_id text,
  origin_name text not null,
  origin_lat double precision not null,
  origin_lng double precision not null,
  destination_place_id text,
  destination_name text not null,
  destination_lat double precision not null,
  destination_lng double precision not null,
  travel_mode text not null default 'DRIVE' check (travel_mode in ('DRIVE','TWO_WHEELER')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique (ride_id, version)
);

alter table public.ride_routes enable row level security;

alter table public.rides
  add column if not exists travel_mode text not null default 'DRIVE'
    check (travel_mode in ('DRIVE','TWO_WHEELER')),
  add column if not exists active_route_version integer;

alter table public.ride_members
  add column if not exists route_progress_m double precision,
  add column if not exists navigation_state text,
  add column if not exists route_version integer;

alter table public.last_locations
  add column if not exists route_progress_m double precision,
  add column if not exists navigation_state text,
  add column if not exists route_version integer;

alter table public.ride_events
  add column if not exists route_progress_m double precision;

create index if not exists ride_routes_ride_version_idx
  on public.ride_routes (ride_id, version desc);
