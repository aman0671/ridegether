import { assertEquals } from "jsr:@std/assert@1";
import { logSecurityEvent } from "./security_log.ts";

Deno.test("security events contain only explicit non-secret fields", () => {
  const lines: string[] = [];

  logSecurityEvent(
    "authorization_failed",
    {
      action: "resolve_event",
      code: "event_resolve_forbidden",
      actorUserId: "user-1",
      scopeId: "ride-1",
    },
    (line) => lines.push(line),
  );

  assertEquals(lines.length, 1);
  assertEquals(JSON.parse(lines[0]), {
    kind: "security_event",
    event: "authorization_failed",
    action: "resolve_event",
    code: "event_resolve_forbidden",
    actorUserId: "user-1",
    scopeId: "ride-1",
  });
});

Deno.test("security events omit absent optional fields", () => {
  const lines: string[] = [];
  logSecurityEvent(
    "authentication_failed",
    { reason: "missing_token" },
    (line) => lines.push(line),
  );

  assertEquals(JSON.parse(lines[0]), {
    kind: "security_event",
    event: "authentication_failed",
    reason: "missing_token",
  });
});

Deno.test("identity cleanup failures log only internal ids and the error class", () => {
  const lines: string[] = [];
  logSecurityEvent(
    "identity_cleanup_failed",
    {
      actorUserId: "user-1",
      errorClass: "StorageError",
      email: "must-not-appear@example.test",
      token: "must-not-appear",
    } as never,
    (line) => lines.push(line),
  );

  assertEquals(JSON.parse(lines[0]), {
    kind: "security_event",
    event: "identity_cleanup_failed",
    actorUserId: "user-1",
    errorClass: "StorageError",
  });
});
