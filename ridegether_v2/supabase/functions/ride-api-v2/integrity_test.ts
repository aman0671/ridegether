import { assertEquals, assertNotEquals } from "jsr:@std/assert@1";
import {
  canonicalizeIntegrityRequestV1,
  formatCoordinate,
  integrityMode,
  sha256Hex,
  verifyIntegrity,
} from "./integrity.ts";

Deno.test("canonicalizeIntegrityRequestV1 is deterministic for identical inputs", () => {
  const a = canonicalizeIntegrityRequestV1("create", "user-1", {
    originName: "Origin",
    originLat: formatCoordinate(12.9716),
  });
  const b = canonicalizeIntegrityRequestV1("create", "user-1", {
    originName: "Origin",
    originLat: formatCoordinate(12.9716),
  });
  assertEquals(a, b);
});

Deno.test("changing a protected field after the hash was generated produces a mismatch", async () => {
  const original = canonicalizeIntegrityRequestV1("create", "user-1", {
    originName: "Origin",
    destinationName: "Destination A",
  });
  const originalHash = await sha256Hex(original);

  // Simulate an attacker swapping the destination after the token/hash pair
  // was generated for the original request.
  const tampered = canonicalizeIntegrityRequestV1("create", "user-1", {
    originName: "Origin",
    destinationName: "Destination B (swapped)",
  });
  const tamperedHash = await sha256Hex(tampered);

  assertNotEquals(originalHash, tamperedHash);
});

Deno.test("formatCoordinate produces stable fixed-precision text", () => {
  assertEquals(formatCoordinate(12.9716), "12.971600");
  assertEquals(formatCoordinate(-77.5), "-77.500000");
  assertEquals(formatCoordinate("not-a-number"), "not-a-number");
  assertEquals(formatCoordinate(null), "");
});

Deno.test("verifyIntegrity reports token_unavailable without a token, never throws", async () => {
  const verdict = await verifyIntegrity({
    integrityToken: undefined,
    expectedRequestHash: "irrelevant",
  });
  assertEquals(verdict, { reason: "token_unavailable", trusted: false });
});

Deno.test("verifyIntegrity reports decode_failed when no service account is configured", async () => {
  const previous = Deno.env.get("GOOGLE_PLAY_INTEGRITY_SERVICE_ACCOUNT");
  Deno.env.delete("GOOGLE_PLAY_INTEGRITY_SERVICE_ACCOUNT");
  try {
    const verdict = await verifyIntegrity({
      integrityToken: "some-token",
      expectedRequestHash: "irrelevant",
    });
    assertEquals(verdict, { reason: "decode_failed", trusted: false });
  } finally {
    if (previous !== undefined) {
      Deno.env.set("GOOGLE_PLAY_INTEGRITY_SERVICE_ACCOUNT", previous);
    }
  }
});

Deno.test("integrityMode defaults to observe and is server-controlled only", () => {
  const previous = Deno.env.get("INTEGRITY_MODE");
  Deno.env.delete("INTEGRITY_MODE");
  try {
    assertEquals(integrityMode(), "observe");
    Deno.env.set("INTEGRITY_MODE", "enforce_sensitive");
    assertEquals(integrityMode(), "enforce_sensitive");
    Deno.env.set("INTEGRITY_MODE", "anything-else");
    assertEquals(integrityMode(), "observe");
  } finally {
    if (previous === undefined) {
      Deno.env.delete("INTEGRITY_MODE");
    } else {
      Deno.env.set("INTEGRITY_MODE", previous);
    }
  }
});
