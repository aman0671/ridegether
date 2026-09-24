-- Phase 7: minimal server-authoritative entitlement foundation.
-- Read/foundation only — no trial-mutation RPC yet (see repo notes: nothing
-- calls it, and the exact trial-eligibility mechanism is still undecided
-- pending Phase 8/9/10). Trial columns exist now so no schema change is
-- needed when that RPC is added later.

create table if not exists public.user_entitlements (
  user_id uuid primary key references auth.users(id) on delete cascade,
  plan text not null default 'free'
    check (plan in ('free', 'trial', 'premium')),
  trial_started_at timestamptz,
  trial_expires_at timestamptz,
  trial_consumed boolean not null default false,
  entitlement_source text not null default 'none'
    check (entitlement_source in ('none', 'trial', 'play_subscription', 'manual', 'promo')),
  entitlement_valid_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (trial_expires_at is null or trial_started_at is not null),
  check (trial_started_at is null or trial_consumed = true),
  check (trial_expires_at is null or trial_expires_at >= trial_started_at)
);

alter table public.user_entitlements enable row level security;
revoke all on public.user_entitlements from anon, authenticated;
-- No policies added: RLS + zero policies = fail-closed, same pattern as every
-- other table in this schema. Only service_role (the edge function) reaches it.
grant select, insert, update on public.user_entitlements to service_role;

-- Lazy get-or-create, called by the entitlement_state action.
create or replace function public.entitlement_get_or_create(p_user_id uuid)
returns setof public.user_entitlements
language plpgsql
security invoker
set search_path = ''
as $fn$
begin
  insert into public.user_entitlements (user_id)
  values (p_user_id)
  on conflict (user_id) do nothing;

  return query select * from public.user_entitlements where user_id = p_user_id;
end;
$fn$;

revoke all on function public.entitlement_get_or_create(uuid) from public, anon, authenticated;
grant execute on function public.entitlement_get_or_create(uuid) to service_role;
