# Phase 19 — Security logging

Status: **Complete and live**

## Implemented events

- `authentication_failed`: missing or invalid bearer token, without recording the token.
- `authorization_failed`: denied member/leader/SOS operations with server-derived user and ride identifiers.
- `rate_limit_exceeded`: action, bounded scope identifier, and retry delay.
- `ride_code_guess_rate_limited`: coarse IP rate-limit activation without recording the raw IP address.
- `integrity_failed`: observe/enforce mode and bounded verdict reason without recording the Integrity token or request body.

The logger accepts an allowlisted record shape. It has no fields for JWTs, passwords, API keys, message text, or coordinates.

## Verification

- Security logger tests: 2 passed.
- `ride-api-v2` contract tests: 95 passed.
- `deno check` of the Edge Function entrypoint: passed.
- Formatting and targeted diff checks: passed.

After explicit owner approval, the tested bundle was deployed as active `ride-api-v2` version 14 with JWT verification enabled.
