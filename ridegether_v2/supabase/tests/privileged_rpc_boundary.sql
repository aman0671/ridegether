begin;

select no_plan();

create temporary view app_privileged_rpcs as
select p.oid, p.oid::regprocedure::text as signature, p.proconfig
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and (
    starts_with(p.proname, 'ride_api_v2_')
    or p.proname in (
      'rate_limit_check', 'sos_route_summary_cache_get',
      'sos_route_summary_cache_put', 'entitlement_get_or_create'
    )
  );

select ok((select count(*) from app_privileged_rpcs) > 0, 'privileged RPC inventory is nonempty');

select ok(
  not has_function_privilege('anon', oid, 'execute'),
  'anonymous clients cannot execute ' || signature
)
from app_privileged_rpcs order by signature;

select ok(
  not has_function_privilege('authenticated', oid, 'execute'),
  'authenticated clients cannot execute ' || signature
)
from app_privileged_rpcs order by signature;

select ok(
  has_function_privilege('service_role', oid, 'execute'),
  'service role retains execution of ' || signature
)
from app_privileged_rpcs order by signature;

select ok(
  'search_path=""' = any(coalesce(proconfig, array[]::text[])),
  'privileged RPC uses an empty search path: ' || signature
)
from app_privileged_rpcs order by signature;

select * from finish();
rollback;