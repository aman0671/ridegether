-- ride_api_v2_end_ride runs as service_role and directly cleans these
-- private tables when a leader ends a ride.
--
-- SELECT is required because PostgreSQL requires SELECT privilege on
-- columns referenced by the DELETE predicate.

grant select, delete
on table private.sos_route_summary_cache
to service_role;

grant select, delete
on table private.rate_limit_counters
to service_role;
