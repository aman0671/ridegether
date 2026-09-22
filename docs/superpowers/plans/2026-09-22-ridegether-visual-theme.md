# Plan: RideGether visual theme (Direction B — Ember Route)

Binding spec: `docs/superpowers/specs/2026-09-22-ridegether-visual-theme-design.md`
Handoff: `.superpowers/sdd/2026-09-22-visual-theme/claude-handoff.md`

Scope reminder: **appearance only.** No changes to Supabase, routing/Places/
Navigation SDK behavior, Android Auto lifecycle/actions, SOS/message delivery
or acknowledgement semantics, navigation mute semantics, the opening video/
logo/launcher icon, keys/signing, or **any map/marker rendering colors**
(route polyline and `rider_marker_renderer.dart` are explicitly untouched per
the approved spec).

Baseline to preserve at the end of every phase: 226 Flutter tests, 29 native
navigation-plugin tests, clean `flutter analyze`, and a successful release
build via `ridegether_v2\scripts\build-android.ps1 -Mode release`.

Evidence device: one connected Android phone (`DUK L09`, Android 9/API 28) is
available in this environment for real phone-portrait screenshots. **No
tablet is currently connected** — tablet-landscape evidence will use the
Windows desktop or Chrome/Edge web Flutter targets resized to a tablet
viewport as the closest available approximation, clearly labeled as such,
until a real tablet is available to confirm.

Each phase below is one focused commit (Phase 4 is split into two commits,
4a/4b, because `live_navigation_screen.dart` is large).

---

## Phase 1 — Theme foundation and reusable components

**Create:**
- `ridegether_v2/lib/core/theme/ride_gether_colors.dart` — every color token from spec §3.1 as named `Color` constants.
- `ridegether_v2/lib/core/theme/ride_gether_theme.dart` — builds the single `ThemeData` (dark `ColorScheme`, `textTheme`, `inputDecorationTheme`, `elevatedButtonTheme`/`outlinedButtonTheme`/`textButtonTheme`, `cardTheme`, `dialogTheme`, `bottomSheetTheme`, `chipTheme`, `iconTheme`) from those tokens, per spec §3.2/§3.3/§3.6.
- `ridegether_v2/lib/core/theme/ride_gether_spacing.dart` — spacing (4/8/12/16/20/24/32) and radius constants from spec §3.3.
- `ridegether_v2/lib/core/widgets/brand_gradient_button.dart` — the primary-CTA button (gradient + glow per spec §3.4/§3.6).
- `ridegether_v2/lib/core/widgets/brand_icon_chip.dart` — the duotone icon-chip pattern (spec §3.5): outline/inactive vs. filled/active, 48dp minimum.
- `ridegether_v2/lib/core/widgets/ambient_background.dart` — the one reusable low-opacity radial-glow background (spec §3.7), parameterized so it's trivial to apply/omit per screen.

**Modify:**
- `ridegether_v2/lib/app.dart` — pass `theme: rideGetherTheme` to `MaterialApp.router`.

**Tests to create:**
- `ridegether_v2/test/core/theme/ride_gether_theme_test.dart` — asserts the resulting `ColorScheme`/text styles match the spec's tokens, and computes contrast ratios for `text.primary`/`text.secondary`/`accent.solid`/`danger.solid` against `bg.base`/`bg.raised` to confirm the ≥4.5:1 rule in spec §7.
- `ridegether_v2/test/core/widgets/brand_gradient_button_test.dart`, `brand_icon_chip_test.dart` — render and tap tests for the two new shared widgets.

**Note on Phase 1's visible effect:** wiring a real `theme:` into `MaterialApp.router` will already change the default look of every screen (AppBars, default button colors, `Card`s, etc. all read the ambient theme automatically), before any screen is explicitly touched later. This is expected — it's the "automatic re-skin" described in spec §2 — and worth screenshotting now as the "before Phase 2" baseline.

**Verify:** `flutter analyze`; the two new test files; full `flutter test` (watch for any pre-existing test that asserts a specific *default* Material color — fix forward if one breaks, since that would be an incidental effect of adding the theme, not a functional regression); `git diff --check`.

**Screenshots:** Home screen only, phone — before (current default Material) and after (theme wired, screen not yet explicitly restyled) — to document the baseline shift.

---

## Phase 2 — Home, Create Ride, Join Ride

**Modify:**
- `ridegether_v2/lib/features/rides/presentation/home_screen.dart` — `AmbientBackground`, brand lockup ("Ride"/"Gether" per spec §3.2 Display style), `BrandGradientButton` (Create Ride) + secondary outlined button (Join Ride).
- `ridegether_v2/lib/features/rides/presentation/create_ride_screen.dart` — `AmbientBackground`; replace the hardcoded `Colors.red` location-error text with `color.danger.solid` (fixes the inconsistency noted in spec §2); autocomplete suggestions rendered as a `bg.raised` card with divided rows instead of bare `ListTile`s on the default surface.
- `ridegether_v2/lib/features/rides/presentation/join_ride_screen.dart` — same background/error-color treatment.
- `ridegether_v2/lib/features/group_riding/presentation/avatar_picker_field.dart` — `accent.solid` ring around the avatar preview once a photo is set.

**Verify:** `flutter analyze`; targeted tests — `ridegether_v2/test/rides/*` covering Home/Create/Join and `ridegether_v2/test/group_riding/*` covering the avatar picker; full `flutter test`; `git diff --check`.

**Screenshots (phone + tablet-viewport approximation):** Home; Create Ride empty; Create Ride with autocomplete suggestions open; Create Ride with a location error; Join Ride empty; Join Ride with an error.

---

## Phase 3 — Route choice and Waiting room

**Modify:**
- `ridegether_v2/lib/features/rides/presentation/route_choice_screen.dart` — `ChoiceChip`s and route-candidate cards via the theme; the floating "Tap a route…" instruction card moves from the default light `Card` to `bg.raised`. **Polyline colors (`_polylineOptions`) are not touched.**
- `ridegether_v2/lib/features/rides/presentation/waiting_room_screen.dart` — real structure for the first time: destination/share-code and rider list in a `bg.raised` card, a small leader tag, `BrandGradientButton` for Start Ride. No new information is shown beyond what's already there today — this is a layout upgrade only.

**Verify:** `flutter analyze`; targeted tests for both screens; full `flutter test`; `git diff --check`.

**Screenshots (phone + tablet-viewport approximation):** Route choice loading; route choice with 2+ candidates and one selected; route choice error+retry; Waiting room as leader (no route yet, then with a route); Waiting room as member.

---

## Phase 4 — Live navigation, Message/Break, SOS, banners, dialogs, errors

### 4a — Overlays, bottom bar, status card

**Modify:**
- `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart` — SOS banner (`errorContainer` → theme danger tokens, keeps its urgency treatment per spec §3.4); message banner (replace the hardcoded `Color(0xffffe0b2)` with `bg.raised` + `accent.solid` coffee icon for breaks); bottom status/diagnostics card → `bg.raised`; group-connectivity error overlay → theme colors; bottom action bar's SOS/Message/Mute/End controls become `BrandIconChip`s.

**Screenshots:** active navigation with SOS banner; active navigation with message banner (regular and break); bottom status/diagnostics card with a sample diagnostic; group-error overlay.

### 4b — Dialogs and sheets, ride-session shell

**Modify:**
- `ridegether_v2/lib/features/navigation/presentation/live_navigation_screen.dart` — SOS hold-to-confirm dialog, message composer bottom sheet (preset chips + custom-text field, 120-character limit unchanged), join-code dialog — all onto `bg.raised` sheets/dialogs with theme buttons.
- `ridegether_v2/lib/features/rides/presentation/live_ride_session_screen.dart` — "Ride finished"/"No route yet" fallback scaffolds and the exit confirmation dialog (danger-solid destructive action, no gradient, per spec §3.6).

**Screenshots:** SOS hold dialog mid-press; message composer sheet (presets + custom text, near the 120-char limit); join-code dialog; exit-confirmation dialog (leader wording and member wording); both fallback scaffolds.

**Verify (both 4a and 4b):** `flutter analyze`; targeted tests for `live_navigation_screen.dart` and `live_ride_session_screen.dart` (the largest existing suites in the project — run them explicitly, not just as part of the full run, since this is the highest-risk phase); full `flutter test`; `git diff --check`.

---

## Phase 5 — Responsive polish

**Modify (as needed, likely small diffs):** any of the Phase 2–4 files where the 16dp/24dp margin rule (spec §6) or the two-column tablet form layout isn't already correct, and the dialog/sheet max-width capping (440dp tablet) generalized from the existing diagnostics-card pattern already in `live_navigation_screen.dart`.

**Android Auto:** no changes. The action-strip icons stay exactly as they are — this was a resolved open item (spec §10, item 3), not part of this plan.

**Verify:** `flutter analyze`; full `flutter test`; `git diff --check`.

**Screenshots:** side-by-side phone-portrait vs. tablet-viewport for every screen touched in Phases 2–4.

---

## Phase 6 — Full regression and sign-off

**Automated:**
```powershell
cd ridegether_v2
flutter analyze
flutter test
git diff --check
```
No native Android code is expected to change anywhere in this plan; if it
unexpectedly does, stop and explain why before proceeding, then also run
`gradlew :app:testDebugUnitTest` and relevant lint checks. Finish with the
project's required release build:
```powershell
ridegether_v2\scripts\build-android.ps1 -Mode release
```

**Manual regression** (per the handoff's verification requirements — run on
the connected phone, and on a tablet if one becomes available before this
phase): cold and warm launch including reduced-motion fallback; Create and
Join Ride; current-location origin and place autocomplete; Motorcycle and Car
route modes; route alternatives, on-map selection, chosen route; leader
start, member join, rejoin, turn-by-turn navigation; rider photos/initials and
route visibility (confirming marker/polyline colors are visually identical to
pre-redesign, since they were intentionally not touched); join code,
navigation mute, Message/Break, SOS, acknowledgement, end/leave; loading,
error, empty, offline/reconnect, keyboard, text-scale, and rotation states.

**Deliverable:** a visual review matrix (one row per approved mockup/state →
its final phone screenshot, tablet screenshot or tablet-viewport
approximation, and a note on any unavoidable platform difference), recorded
in `.superpowers/sdd/2026-09-22-visual-theme/` alongside the existing sample
files (git-ignored working area, consistent with how the direction samples
were stored).

**Commit:** documentation/evidence only — no app code changes in this phase
unless the manual regression above surfaces something to fix, in which case
fix it, re-run the automated checks, and note the fix explicitly before
closing out.
