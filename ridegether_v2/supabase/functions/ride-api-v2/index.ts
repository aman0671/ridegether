import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { createSupabaseRideApiDeps, handleRideApiAction } from "./handler.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const token = (req.headers.get("Authorization") ?? "").replace(
    /^Bearer\s+/i,
    "",
  );
  if (!token) return json({ error: "unauthorized" }, 401);
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const client = createClient(url, secret, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data, error } = await client.auth.getUser(token);
    if (error || !data.user) return json({ error: "unauthorized" }, 401);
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
      ["place_search", "place_details", "route_options", "sos_route_summary"]
        .includes(String(body.action)) && !googleKey
    ) {
      return json({ error: "google_not_configured" }, 503);
    }
    const result = await handleRideApiAction(
      createSupabaseRideApiDeps(client, googleKey),
      { userId: data.user.id },
      body,
    );
    return json(result, result.error ? 400 : 200);
  } catch (error) {
    console.error(
      "ride-api-v2 request failed",
      error instanceof Error ? error.message : "backend failure",
    );
    return json({ error: "server_error" }, 500);
  }
});
