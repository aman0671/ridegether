-- Phase 4: server-side rate limiting + SOS route-summary caching.
--
-- Storage lives in the `private` schema (never exposed via PostgREST, which
-- only serves the `public` schema for this project). The only way in is a
-- security-definer wrapper function in `public`, executable by service_role
-- only, so the edge function (which authenticates as service_role) is the sole
-- caller and neither anon nor authenticated roles can read/write counters or
-- invoke the limiter directly.

create schema if not exists private;

create table if not exists private.rate_limit_counters (
  subject text not null,               -- e.g. 'user:<uuid>' or 'ip:<address>'
  action text not null,                -- server-chosen action name, never client input
  scope_id text not null default '-',  -- e.g. rideId, or '-' when the action is user-scoped only
  window_seconds integer not null,
  window_start timestamptz not null,
  count integer not null,
  primary key (subject, action, scope_id, window_seconds)
);

create index if not exists rate_limit_counters_window_idx
  on private.rate_limit_counters (window_start);

alter table private.rate_limit_counters enable row level security;
revoke all on private.rate_limit_counters from public, anon, authenticated;

-- Atomic fixed-window increment-and-check. Single INSERT ... ON CONFLICT DO UPDATE
-- statement, so concurrent Edge Function instances serialize on the row lock and
-- cannot bypass the limit via race conditions.
create or replace function public.rate_limit_check(
  p_subject text,
  p_action text,
  p_scope_id text,
  p_window_seconds integer,
  p_max_count integer
) returns table(allowed boolean, retry_after_seconds integer)
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_now timestamptz := clock_timestamp();
  v_count integer;
  v_window_start timestamptz;
begin
  insert into private.rate_limit_counters as c
    (subject, action, scope_id, window_seconds, window_start, count)
  values (p_subject, p_action, coalesce(p_scope_id, '-'), p_window_seconds, v_now, 1)
  on conflict (subject, action, scope_id, window_seconds) do update
    set count = case
          when c.window_start <= v_now - make_interval(secs => p_window_seconds)
            then 1
          else c.count + 1
        end,
        window_start = case
          when c.window_start <= v_now - make_interval(secs => p_window_seconds)
            then v_now
          else c.window_start
        end
  returning c.count, c.window_start into v_count, v_window_start;

  return query select
    v_count <= p_max_count,
    greatest(
      0,
      p_window_seconds - floor(extract(epoch from (v_now - v_window_start)))::integer
    );
end;
$fn$;

revoke all on function public.rate_limit_check(text, text, text, integer, integer)
  from public, anon, authenticated;
grant execute on function public.rate_limit_check(text, text, text, integer, integer)
  to service_role;

-- SOS route-summary cache: avoids re-billing Google Routes on rapid repeat/poll
-- requests from the same responder for the same SOS event, without ever
-- throttling a genuine emergency request outright.
create table if not exists private.sos_route_summary_cache (
  event_id uuid not null,
  member_id uuid not null,
  summary jsonb not null,
  calculated_at timestamptz not null,
  primary key (event_id, member_id)
);

alter table private.sos_route_summary_cache enable row level security;
revoke all on private.sos_route_summary_cache from public, anon, authenticated;

create or replace function public.sos_route_summary_cache_get(
  p_event_id uuid,
  p_member_id uuid,
  p_max_age_seconds integer
) returns jsonb
language sql
security definer
stable
set search_path = ''
as $fn$
  select summary
  from private.sos_route_summary_cache
  where event_id = p_event_id
    and member_id = p_member_id
    and calculated_at >= clock_timestamp() - make_interval(secs => p_max_age_seconds);
$fn$;

create or replace function public.sos_route_summary_cache_put(
  p_event_id uuid,
  p_member_id uuid,
  p_summary jsonb
) returns void
language plpgsql
security definer
set search_path = ''
as $fn$
begin
  insert into private.sos_route_summary_cache (event_id, member_id, summary, calculated_at)
  values (p_event_id, p_member_id, p_summary, clock_timestamp())
  on conflict (event_id, member_id) do update
    set summary = excluded.summary,
        calculated_at = excluded.calculated_at;
end;
$fn$;

revoke all on function public.sos_route_summary_cache_get(uuid, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.sos_route_summary_cache_get(uuid, uuid, integer)
  to service_role;

revoke all on function public.sos_route_summary_cache_put(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.sos_route_summary_cache_put(uuid, uuid, jsonb)
  to service_role;
