export type SecurityEventName =
  | "authentication_failed"
  | "authorization_failed"
  | "rate_limit_exceeded"
  | "ride_code_guess_rate_limited"
  | "integrity_failed"
  | "identity_cleanup_failed";

export type SecurityEventFields = {
  action?: string;
  code?: string;
  actorUserId?: string;
  scopeId?: string;
  retryAfterSeconds?: number;
  reason?: string;
  mode?: string;
  errorClass?: string;
};

type SecurityLogWriter = (line: string) => void;

export function logSecurityEvent(
  event: SecurityEventName,
  fields: SecurityEventFields = {},
  write: SecurityLogWriter = (line) => console.warn(line),
): void {
  const record: Record<string, string | number> = {
    kind: "security_event",
    event,
  };
  for (
    const key of [
      "action",
      "code",
      "actorUserId",
      "scopeId",
      "reason",
      "mode",
      "errorClass",
    ] as const
  ) {
    const value = fields[key];
    if (value !== undefined) record[key] = value;
  }
  if (fields.retryAfterSeconds !== undefined) {
    record.retryAfterSeconds = fields.retryAfterSeconds;
  }
  write(JSON.stringify(record));
}
