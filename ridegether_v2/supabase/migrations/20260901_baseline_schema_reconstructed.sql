-- Reconstructed baseline schema for the pre-existing RideGether Supabase backend.
--
-- IMPORTANT: this is NOT the verified production schema. The real project's table
-- definitions were not available in this planning workspace, so this file rebuilds
-- the minimum shape described in
-- docs/superpowers/specs/2026-09-13-ridegether-v2-design.md (Section 13) so that
-- Stage 1's ride_routes migration (20260913_ride_routes.sql) and the ride-api Edge
-- Function have real tables to reference. Reconcile this against the actual
-- production schema before ever applying it to the real project.

create table if not exists public.rides (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text,
  leader_user_id uuid not null references auth.users(id),
  status text not null default 'waiting' check (status in ('waiting','active','ended')),
  origin_place_id text,
  origin_name text not null,
  origin_lat double precision not null,
  origin_lng double precision not null,
  destination_place_id text,
  destination_name text not null,
  destination_lat double precision not null,
  destination_lng double precision not null,
  behind_threshold_m integer not null default 800 check (behind_threshold_m > 0),
  started_at timestamptz,
  ended_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.ride_members (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  user_id uuid not null references auth.users(id),
  display_name text not null,
  role text not null check (role in ('leader','rider')),
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  last_seen_at timestamptz,
  unique (ride_id, user_id)
);

create table if not exists public.ride_access (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  user_id uuid not null references auth.users(id),
  member_id uuid not null references public.ride_members(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (ride_id, user_id)
);

create table if not exists public.last_locations (
  ride_id uuid not null references public.rides(id) on delete cascade,
  member_id uuid not null references public.ride_members(id) on delete cascade,
  latitude double precision not null,
  longitude double precision not null,
  speed_mps double precision,
  heading_deg double precision,
  accuracy_m double precision,
  recorded_at timestamptz not null default now(),
  primary key (ride_id, member_id)
);

create table if not exists public.ride_events (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  member_id uuid not null references public.ride_members(id) on delete cascade,
  type text not null check (type in ('talk','regroup','fuel','break','sos','falling_behind','stopped')),
  status text not null default 'open' check (status in ('open','acknowledged','resolved')),
  payload jsonb,
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);

alter table public.rides enable row level security;
alter table public.ride_members enable row level security;
alter table public.ride_access enable row level security;
alter table public.last_locations enable row level security;
alter table public.ride_events enable row level security;

create index if not exists rides_code_idx on public.rides (code);
create index if not exists ride_members_ride_idx on public.ride_members (ride_id);
create index if not exists ride_access_user_idx on public.ride_access (user_id);
create index if not exists ride_events_ride_idx on public.ride_events (ride_id);
