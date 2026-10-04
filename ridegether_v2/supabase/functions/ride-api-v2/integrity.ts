// Reusable Google Play Integrity (Standard API) verification. Decoupled from
// any specific action so Phase 7+ (activate_trial, verify_purchase,
// claim_ad_reward, expensive-API abuse, etc.) can reuse it without redesign.
//
// Request binding is verified SERVER-SIDE: a client-supplied requestHash is
// never trusted directly. Callers must independently recompute the expected
// hash from their own server-verified request data (see
// `canonicalizeIntegrityRequestV1`) and pass it in as `expectedRequestHash`;
// this module only compares that against what Google's decoded token says
// was actually bound at token-request time.

const PACKAGE_NAME = "app.ridegether.mobile";
const PLAY_INTEGRITY_SCOPE = "https://www.googleapis.com/auth/playintegrity";

export type IntegrityVerdictReason =
  | "token_unavailable"
  | "decode_failed"
  | "request_hash_mismatch"
  | "app_not_recognized"
  | "device_integrity_not_met"
  | "trusted";

export interface IntegrityVerdict {
  reason: IntegrityVerdictReason;
  trusted: boolean;
  appIntegrityVerdict?: string;
  deviceIntegrityVerdicts?: string[];
  accountLicensingVerdict?: string;
}

export type IntegrityMode = "observe" | "enforce_sensitive";

/** Server-controlled — never influenced by client input. */
export function integrityMode(): IntegrityMode {
  return Deno.env.get("INTEGRITY_MODE") === "enforce_sensitive"
    ? "enforce_sensitive"
    : "observe";
}

/** Deterministic v1 canonicalization. MUST match the Flutter-side
 * `IntegrityRequestSigner.canonicalizeV1` field-for-field — adding a field
 * for a new operation requires the identical addition on the client. */
export function canonicalizeIntegrityRequestV1(
  operation: string,
  userId: string,
  fields: Record<string, string>,
): string {
  const lines = [
    "ridegether-integrity-v1",
    `operation=${operation}`,
    `userId=${userId}`,
  ];
  for (const [key, value] of Object.entries(fields)) {
    lines.push(`${key}=${value}`);
  }
  return lines.join("\n");
}

/** Fixed-precision so Dart's `toStringAsFixed(6)` and this always agree. */
export function formatCoordinate(value: unknown): string {
  return typeof value === "number" && Number.isFinite(value)
    ? value.toFixed(6)
    : String(value ?? "");
}

export async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(input),
  );
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function base64Url(bytes: ArrayBuffer | Uint8Array): string {
  const array = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let binary = "";
  for (const byte of array) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replaceAll(
    "=",
    "",
  );
}

let cachedAccessToken: { token: string; expiresAt: number } | null = null;

function logIntegrityDiagnostic(stage: string, status?: number): void {
  const record: Record<string, string | number> = {
    kind: "integrity_diagnostic",
    stage,
  };
  if (status !== undefined) record.status = status;
  console.warn(JSON.stringify(record));
}

async function getAccessToken(): Promise<string | null> {
  const now = Date.now();
  if (cachedAccessToken && cachedAccessToken.expiresAt > now + 30_000) {
    return cachedAccessToken.token;
  }
  const raw = Deno.env.get("GOOGLE_PLAY_INTEGRITY_SERVICE_ACCOUNT");
  if (!raw) {
    logIntegrityDiagnostic("service_account_missing");
    return null;
  }

  let serviceAccount: { client_email: string; private_key: string };
  try {
    serviceAccount = JSON.parse(raw);
  } catch {
    logIntegrityDiagnostic("service_account_invalid_json");
    return null;
  }

  const iat = Math.floor(now / 1000);
  const header = { alg: "RS256", typ: "JWT" };
  const claim = {
    iss: serviceAccount.client_email,
    scope: PLAY_INTEGRITY_SCOPE,
    aud: "https://oauth2.googleapis.com/token",
    iat,
    exp: iat + 3600,
  };
  const encoder = new TextEncoder();
  const unsigned = `${base64Url(encoder.encode(JSON.stringify(header)))}.${
    base64Url(encoder.encode(JSON.stringify(claim)))
  }`;

  const pemBody = serviceAccount.private_key
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\s/g, "");
  const keyBytes = Uint8Array.from(atob(pemBody), (char) => char.charCodeAt(0));
  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    keyBytes,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    encoder.encode(unsigned),
  );
  const jwt = `${unsigned}.${base64Url(signature)}`;

  const tokenResponse = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });
  if (!tokenResponse.ok) {
    logIntegrityDiagnostic("oauth_token_http_error", tokenResponse.status);
    return null;
  }
  const tokenJson = await tokenResponse.json();
  if (typeof tokenJson.access_token !== "string") {
    logIntegrityDiagnostic("oauth_access_token_missing");
    return null;
  }
  cachedAccessToken = {
    token: tokenJson.access_token,
    expiresAt: now + (Number(tokenJson.expires_in) || 3600) * 1000,
  };
  return cachedAccessToken.token;
}

/** Never throws — always resolves to a verdict, so a Google/network failure
 * can never break the calling business action (Phase 6 is observe-only, and
 * future enforce modes should decide based on the returned verdict, not on
 * an exception escaping this function). */
export async function verifyIntegrity(input: {
  integrityToken: unknown;
  expectedRequestHash: string;
}): Promise<IntegrityVerdict> {
  try {
    if (typeof input.integrityToken !== "string" || !input.integrityToken) {
      return { reason: "token_unavailable", trusted: false };
    }
    const accessToken = await getAccessToken();
    if (!accessToken) return { reason: "decode_failed", trusted: false };

    const response = await fetch(
      `https://playintegrity.googleapis.com/v1/${PACKAGE_NAME}:decodeIntegrityToken`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ integrityToken: input.integrityToken }),
      },
    );
    if (!response.ok) {
      logIntegrityDiagnostic("decode_http_error", response.status);
      return { reason: "decode_failed", trusted: false };
    }

    const payload = await response.json().catch(() => null);
    if (!payload) {
      logIntegrityDiagnostic("decode_invalid_json");
      return { reason: "decode_failed", trusted: false };
    }

    const tokenPayload = payload.tokenPayloadExternal;
    if (!tokenPayload) {
      logIntegrityDiagnostic("decode_payload_missing");
      return { reason: "decode_failed", trusted: false };
    }

    const decodedHash = tokenPayload.requestDetails?.requestHash;
    if (decodedHash !== input.expectedRequestHash) {
      return { reason: "request_hash_mismatch", trusted: false };
    }

    const appVerdict = tokenPayload.appIntegrity?.appRecognitionVerdict as
      | string
      | undefined;
    if (
      tokenPayload.appIntegrity?.packageName !== PACKAGE_NAME ||
      appVerdict !== "PLAY_RECOGNIZED"
    ) {
      return {
        reason: "app_not_recognized",
        trusted: false,
        appIntegrityVerdict: appVerdict,
      };
    }

    const deviceVerdicts = tokenPayload.deviceIntegrity
      ?.deviceRecognitionVerdict as string[] | undefined;
    if (!deviceVerdicts?.includes("MEETS_DEVICE_INTEGRITY")) {
      return {
        reason: "device_integrity_not_met",
        trusted: false,
        appIntegrityVerdict: appVerdict,
        deviceIntegrityVerdicts: deviceVerdicts,
      };
    }

    return {
      reason: "trusted",
      trusted: true,
      appIntegrityVerdict: appVerdict,
      deviceIntegrityVerdicts: deviceVerdicts,
      accountLicensingVerdict: tokenPayload.accountDetails
        ?.appLicensingVerdict as string | undefined,
    };
  } catch {
    logIntegrityDiagnostic("verification_exception");
    return { reason: "decode_failed", trusted: false };
  }
}
