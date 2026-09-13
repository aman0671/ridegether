# RideGether V2 — Next Steps After Stage 1

Stage 1 is fully implemented and committed locally (commits `4bfecf2`..`9a8ce26` on `main`,
see [ridegether_v2/docs/testing/stage-1-checklist.md](ridegether_v2/docs/testing/stage-1-checklist.md)
for automated test results). Everything below requires either your explicit go-ahead for a remote
change, or tooling/hardware this machine doesn't have. Nothing here has been done yet.

## Heads-up: the plan text already contains project-looking credentials

Task 9 of the Stage 1 plan includes an example run command with what look like a real, already
existing Supabase project URL, publishable key, and Google Map ID:

- `SUPABASE_URL=https://gzwvfaopdrkhfjopblnu.supabase.co`
- `SUPABASE_PUBLISHABLE_KEY=SUPABASE_PUBLISHABLE_KEY`
- `GOOGLE_MAP_ID=9f79cd4c4982c43f69482527`

These are safe to be public by design (a Supabase publishable/anon key and a Maps "Map ID" are both
meant for client-side use, protected by RLS/API restrictions — unlike a service-role key). If this is
your real, existing production project (the one behind the current browser MVP):

- It likely **already has a real schema and a real `ride-api` function** — the reconstructed ones in
  this repo are a best-effort guess and may not match. Compare before running `supabase db push` or
  `supabase functions deploy ride-api` against this project.
- **Do not deploy the reconstructed `ride-api` over the real one** without first checking what the
  live function currently does (`supabase functions download ride-api`, or read it in the dashboard)
  — the live website may depend on its current exact behavior, and overwriting it could break the
  browser MVP you asked me not to touch.
- Safer option for testing Stage 1: deploy the reconstructed function under a different name (e.g.
  `ride-api-v2`) and point the app at that, or use a separate dev/staging Supabase project, until
  fully reconciled.

Tell me whether to reuse this project as-is, reconcile first, or use a separate project.

## 0. First: reconcile the reconstructed backend

This workspace never contained the real `ride-api` Edge Function or Supabase schema — only the
planning docs. Stage 1 rebuilt both from
[docs/superpowers/specs/2026-09-13-ridegether-v2-design.md](docs/superpowers/specs/2026-09-13-ridegether-v2-design.md),
clearly marked as a reconstruction in code comments:

- `ridegether_v2/supabase/migrations/20260901_baseline_schema_reconstructed.sql`
- `ridegether_v2/supabase/migrations/20260913_ride_routes.sql`
- `ridegether_v2/supabase/functions/ride-api/index.ts`

**Before doing anything in section 1 or 2 below**, compare these against your real Supabase project's
actual `rides` / `ride_members` / `ride_access` / `last_locations` / `ride_events` tables and the real
`ride-api` function. Adjust column names/behavior to match reality, or tell me what the real schema/
function look like and I'll reconcile them for you.

## 1. Apply the database migrations (remote change — needs your go-ahead)

Requires the [Supabase CLI](https://supabase.com/docs/guides/cli/getting-started) (not installed on
this machine — install via `scoop install supabase` after `scoop bucket add supabase
https://github.com/supabase/scoop-bucket.git`, or download the Windows binary from the
[CLI releases page](https://github.com/supabase/cli/releases)).

From `ridegether_v2/`:

```powershell
supabase login
supabase link --project-ref <your-project-ref>
supabase db push
```

Verify afterward with the query already noted in the Stage 1 plan (checks `ride_routes` + new columns
exist and RLS is enabled).

## 2. Deploy the `ride-api` Edge Function (remote change — needs your go-ahead)

```powershell
supabase secrets set GOOGLE_WEB_SERVICES_API_KEY=<your-places-and-routes-key>
supabase functions deploy ride-api
```

- Keep `verify_jwt` enabled (default) — do not deploy with `--no-verify-jwt`.
- The `GOOGLE_WEB_SERVICES_API_KEY` must be restricted to **Places API (New)** and **Routes API**
  only, and must never appear in the Flutter app.

## 3. Google Cloud Console setup (remote change — needs your go-ahead)

In the existing Google Cloud project behind the current RideGether backend:

1. **APIs & Services → Library**: enable **Navigation SDK**, **Maps SDK for Android**, **Maps SDK for
   iOS**. Confirm **Routes API** and **Places API (New)** are already enabled (used server-side).
2. **APIs & Services → Credentials → Create Credentials → API key**, create two *separate* keys:
   - **Android key** — Application restriction: Android apps, package `app.ridegether.mobile` +
     debug/release SHA-1 fingerprints. API restriction: Navigation SDK + Maps SDK for Android only.
   - **iOS key** — Application restriction: iOS apps, bundle ID `app.ridegether.mobile`. API
     restriction: Navigation SDK for iOS + Maps SDK for iOS only.
3. Put the Android key in `ridegether_v2/android/app/secrets.properties` (git-ignored; copy from
   `secrets.properties.example`) as `MAPS_API_KEY=...`.
4. Put the iOS key in `ridegether_v2/ios/Flutter/Secrets.xcconfig` (git-ignored; copy from
   `Secrets.xcconfig.example`) as `GOOGLE_MAPS_API_KEY = ...`.

## 4. Local tooling to actually run/build the app

- **Android**: install [Android Studio](https://developer.android.com/studio) (bundles the Android
  SDK). On first launch it walks through SDK component + license setup. After that, `flutter doctor`
  should show the Android toolchain as ✅.
- **iOS**: impossible to build on this Windows machine. Needs a Mac with Xcode, or a cloud macOS CI
  (e.g. Codemagic, GitHub Actions macOS runners) — set up when you're ready for iOS device testing.

## 5. Once sections 1-4 are done: run the manual verification checklist

Sections 2-4 of
[ridegether_v2/docs/testing/stage-1-checklist.md](ridegether_v2/docs/testing/stage-1-checklist.md):
Android leader + iPhone rider, late-join routing on real devices, and confirming raw backend errors
never surface to users.

## 6. After Stage 1 is fully verified: start Stage 2

[docs/superpowers/plans/2026-09-13-ridegether-v2-stage-2-navigation.md](docs/superpowers/plans/2026-09-13-ridegether-v2-stage-2-navigation.md)
— embedded turn-by-turn navigation, late join into active navigation, off-route rejoin.
