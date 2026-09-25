import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const migrationUrl = new URL(
  "../migrations/20260925000000_play_compliance_deletion.sql",
  import.meta.url,
);
const deployUrl = new URL("../deploy/android_live_upgrade.sql", import.meta.url);

test("migration defines the fail-closed identity cleanup queue", () => {
  const sql = readFileSync(migrationUrl, "utf8");

  assert.match(
    sql,
    /create table(?: if not exists)? private\.pending_identity_cleanup/i,
  );
  assert.match(sql, /alter table private\.pending_identity_cleanup enable row level security/i);
  assert.match(
    sql,
    /revoke all on private\.pending_identity_cleanup from public, anon, authenticated/i,
  );
});

test("end ride queues identities and deletes the complete ride", () => {
  const sql = readFileSync(migrationUrl, "utf8");
  const start = sql.indexOf("create function public.ride_api_v2_end_ride");
  const end = sql.indexOf(
    "create or replace function public.ride_api_v2_prepare_account_deletion",
  );
  const body = sql.slice(start, end);

  assert.ok(start >= 0 && end > start);
  assert.match(body, /insert into private\.pending_identity_cleanup/i);
  assert.match(body, /delete from private\.sos_route_summary_cache/i);
  assert.match(body, /delete from private\.rate_limit_counters/i);
  assert.match(body, /delete from public\.rides/i);
  assert.match(body, /cleanupUserIds/);
});

test("account deletion requires explicit leader confirmation", () => {
  const sql = readFileSync(migrationUrl, "utf8");

  assert.match(
    sql,
    /create or replace function public\.ride_api_v2_prepare_account_deletion/i,
  );
  assert.match(
    sql,
    /create or replace function public\.ride_api_v2_has_active_membership/i,
  );
  assert.match(
    sql,
    /create or replace function public\.ride_api_v2_finish_identity_cleanup/i,
  );
  assert.match(
    sql,
    /create or replace function public\.ride_api_v2_get_pending_identity_cleanup/i,
  );
  assert.match(
    sql,
    /create or replace function public\.ride_api_v2_record_identity_cleanup_failure/i,
  );
  assert.match(sql, /leader_must_end_before_account_delete/);
  assert.match(sql, /delete_linked_account\s*=\s*true/i);
  assert.match(sql, /delete from public\.user_entitlements/i);
});

test("leave and rejoin preserve one membership", () => {
  const sql = readFileSync(migrationUrl, "utf8");

  assert.match(sql, /create or replace function public\.ride_api_v2_join/i);
  assert.match(sql, /set\s+left_at\s*=\s*null/i);
  assert.match(sql, /create or replace function public\.ride_api_v2_leave_ride/i);
  assert.match(sql, /set left_at\s*=\s*now\(\)/i);
});

test("deployment bundle ends with the reviewed migration", () => {
  const normalize = (value) => value.replaceAll("\r\n", "\n").trimEnd();
  const migration = normalize(readFileSync(migrationUrl, "utf8"));
  const deploy = normalize(readFileSync(deployUrl, "utf8"));

  assert.ok(deploy.endsWith(migration));
});
