# Task 7 Review Record: Public Privacy And Account-Deletion Site

Date: 2026-09-26
Status: Task 7 complete locally. Task 8 documentation complete. No deploy performed; Task 9 is next.

## Authoritative Share Contract

The user clarified that production behavior is authoritative: preserve `/?ride=<CODE>` and keep `/ride/:code` unsupported with HTTP 404. Do not add a `/ride/*` rewrite. The updated Task 7 packet, design, and master plan now agree with this behavior.

## Unauthenticated Capture

Public source responses were fetched without credentials and not saved locally. Their SHA-256 hashes are:

- `https://ridegether.netlify.app/` (HTTP 200, 484 bytes): `a6fdca9c29ea359bedd78a60ffafea4fb3bd67fff0658e764a72b97f59b41d41`
- `https://ridegether.netlify.app/styles.css` (HTTP 200, 4,794 bytes): `0352ffb09e7f991a0ffbaca2af11fedff74c2973f7cadeec4d10de1cda27734a`
- `https://ridegether.netlify.app/app.js` (HTTP 200, 21,575 bytes): `4a98150b3b9a6cd87d783f5da3a86b9ee04e2d528ee78f5a91c898d3ddcbab09`

The deployed `app.js` reads `ride` from the query string (`rideCodeFromUrl`) and creates share links as `/?ride=<CODE>` (`shareUrl`). After ride creation it replaces the URL with the same query-share form. A query-share request for `/?ride=TEST-CODE` returns the same root HTML (HTTP 200).

The direct path `https://ridegether.netlify.app/ride/TEST-CODE` returns HTTP 404. The public source contains no `/ride/:code` path handler. This is the authoritative unsupported-path behavior and must remain unchanged.

## Configuration Handling

The captured public `app.js` contains `supabaseKey` and `googleMapsKey` configuration values. Gitleaks 8.30.1 scanned the 21,543-byte script with redaction and reported `generic-api-key` and `gcp-api-key` findings. Values were not printed, saved, or copied. The local app script instead reads `window.RIDEGETHER_CONFIG`, generated into ignored `runtime-config.js` from these Netlify environment variable names: `RIDEGETHER_SUPABASE_URL`, `RIDEGETHER_SUPABASE_ANON_KEY`, `RIDEGETHER_GOOGLE_MAPS_API_KEY`, `RIDEGETHER_GOOGLE_MAP_ID`, and optional `RIDEGETHER_RIDE_API_FUNCTION` (defaults to `ride-api-v2`).

The offline build generates blank client config if those variables are absent; the root/share UI remains available, while backend/map operations require the environment values. Configure them in Netlify before a future preview. Their values are not in the repository or this record.

## Implementation And Verification

- Preserved the captured root app and query share behavior `/?ride=<CODE>`; `/ride/:code` remains unsupported/404 and `_redirects` adds no `/ride/*` or catch-all rewrite.
- Reproduced the captured root shell/styles/app behavior, added the canonical `/privacy`, `/delete-account`, and `/delete-requested` pages, and retained the existing `/terms.html` link via the user-approved extra compatibility file.
- The Netlify form is named `ridegether-account-deletion`, with hidden form name, email, bot-field honeypot, required consent checkbox, and `/delete-requested` action. Copy states that the request starts verification and is not itself deletion.
- Privacy copy covers precise/background active-ride location, same-ride sharing, Supabase/Google/Netlify providers, no advertising, ride-end deletion, account deletion, cleanup retries, security, contact, and effective date.
- RED: `node --test ridegether_site/test/site_contract.test.mjs` -> 8 tests total, 1 hash-record test passed and 7 content tests failed because implementation files were absent.
- GREEN: `node --test ridegether_site/test/site_contract.test.mjs` -> 8 tests passed.
- Build: `npx --yes netlify-cli build --offline` -> Netlify Build Complete. The normal linked build requires a project ID; offline build avoids linking/API calls. No deploy occurred.
- Ignore/staging: `.netlify/`, generated runtime config, and site outputs are ignored. The staged patch contains only the approved files; generated config was not staged.
- Security: staged Gitleaks scan with `--redact` processed 48,890 bytes and found no leaks.

## Worktree Preservation

- Production hashes recorded: root `a6fdca9c29ea359bedd78a60ffafea4fb3bd67fff0658e764a72b97f59b41d41`, CSS `0352ffb09e7f991a0ffbaca2af11fedff74c2973f7cadeec4d10de1cda27734a`, app JS `4a98150b3b9a6cd87d783f5da3a86b9ee04e2d528ee78f5a91c898d3ddcbab09`, Terms `d1c09e9a1814ecfacd165275b7df29d393c258a280cf5bede8e5794859dd425d`.
- Preflight publish clone was clean at Task 6 commit `88f1427447c129f27284e21f9d1e9f8f4aac1ae5`.
- Eleven source/publish hashes matched after mirroring: Task 7’s ten site paths plus the user-approved `terms.html` compatibility page.
- Commit: `7931347233dc00516761dd78d35658f605424c6e`, `feat(web): add privacy and account deletion pages`. Publish clone is clean and committed diff passes `git diff HEAD^ HEAD --check`.
- The source `.gitignore` had pre-existing security-ignore changes; publish staging retained those baseline rules and added only Task 7’s four ignore patterns.
- Task 5’s live browser-launch and non-production account-deletion checks remain pending as recorded in its review note.
- No Netlify deploy occurred. No reset, clean, restore, stash, or source commit was used. No `.netlify/state.json`, credentials, or production deployment metadata were copied.
