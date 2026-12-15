import { createClient } from "npm:@supabase/supabase-js@2.50.0";
import { createSupabaseRideApiDeps, handleRideApiAction } from "./handler.ts";
import { logSecurityEvent } from "./security_log.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (
  body: unknown,
  status = 200,
  extraHeaders?: Record<string, string>,
) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, ...extraHeaders, "Content-Type": "application/json" },
  });

// Coarse secondary ceiling on top of the primary per-user limit, so a client
// rotating accounts still can't brute-force ride codes from one IP. Deliberately
// generous and never the primary identity signal.
const IP_ACTION_LIMITS: Record<
  string,
  { windowSeconds: number; maxCount: number }
> = {
  ride_lookup: { windowSeconds: 60, maxCount: 60 },
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const token = (req.headers.get("Authorization") ?? "").replace(
    /^Bearer\s+/i,
    "",
  );
  if (!token) {
    logSecurityEvent("authentication_failed", { reason: "missing_token" });
    return json({ error: "unauthorized" }, 401);
  }
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const client = createClient(url, secret, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data, error } = await client.auth.getUser(token);
    if (error || !data.user) {
      logSecurityEvent("authentication_failed", { reason: "invalid_token" });
      return json({ error: "unauthorized" }, 401);
    }
    let body: Record<string, unknown>;
    try {
      body = await req.json();
      if (!body || Array.isArray(body) || typeof body !== "object") {
        throw new Error("invalid");
      }
    } catch {
      return json({ error: "invalid_json" }, 400);
    }
    const googleKey = Deno.env.get("GOOGLE_WEB_SERVICES_API_KEY") ?? "";
    if (
      [
        "place_search",
        "place_details",
        "along_route_search",
        "route_options",
        "sos_route_summary",
      ]
        .includes(String(body.action)) && !googleKey
    ) {
      return json({ error: "google_not_configured" }, 503);
    }
    const ipAction = String(body.action);
    const ipLimit = IP_ACTION_LIMITS[ipAction];
    if (ipLimit) {
      const clientIp = (req.headers.get("x-forwarded-for") ?? "")
        .split(",")[0].trim() || "unknown";
      const { data: ipCheck, error: ipError } = await client.rpc(
        "rate_limit_check",
        {
          p_subject: `ip:${clientIp}`,
          p_action: ipAction,
          p_scope_id: "-",
          p_window_seconds: ipLimit.windowSeconds,
          p_max_count: ipLimit.maxCount,
        },
      ).single() as {
        data: { allowed: boolean; retry_after_seconds: number } | null;
        error: unknown;
      };
      if (ipError) throw ipError;
      if (!ipCheck?.allowed) {
        logSecurityEvent("ride_code_guess_rate_limited", {
          action: ipAction,
          retryAfterSeconds: ipCheck?.retry_after_seconds ?? 60,
        });
        return json({ error: "rate_limited" }, 429, {
          "Retry-After": String(ipCheck?.retry_after_seconds ?? 60),
        });
      }
    }
    const result = await handleRideApiAction(
      createSupabaseRideApiDeps(
        client,
        googleKey,
        Deno.env.get("ACTIVE_ROUTE_CANDIDATE_PROOF_SECRET"),
      ),
      { userId: data.user.id },
      body,
    );
    if (result.error === "rate_limited") {
      const retryAfter = typeof result.retryAfterSeconds === "number"
        ? result.retryAfterSeconds
        : 60;
      return json(result, 429, { "Retry-After": String(retryAfter) });
    }
    return json(result, result.error ? 400 : 200);
  } catch (error) {
    console.error(
      "ride-api-v2 request failed",
      error instanceof Error ? error.message : "backend failure",
    );
    return json({ error: "server_error" }, 500);
  }
});
