# RideGether visual theme — design specification (Direction B: Ember Route)

Status: **approved** (Direction B, with map/marker colors kept unchanged per owner feedback)
Source handoff: `.superpowers/sdd/2026-09-22-visual-theme/claude-handoff.md`
Approved sample: `.superpowers/sdd/2026-09-22-visual-theme/direction-samples.html` (Direction B panel)

## 1. Scope and assumptions carried forward

The owner approved **Direction B — "Ember Route"** from the three sample panels.
Two of the four original approval questions were not explicitly answered; this
spec proceeds on the following assumptions, called out so they are easy to
correct before implementation:

- **Dark theme only.** No light/day variant is defined. Every existing brand
  asset (opening fallback, logo, icon) is dark-only, and no light-mode UI
  exists today to preserve.
- **The palette extracted from the approved logo/icon plus the existing
  `Color(0xFF020B12)` fallback is treated as authoritative.** No separate
  brand guide exists in the repository.

If either assumption is wrong, say so before implementation starts; both are
cheap to correct at the spec stage and expensive after Phase 1 lands.

Functional guardrails from the handoff are unchanged and repeated here for
completeness: no changes to Supabase, routing/Places/Navigation SDK behavior,
Android Auto lifecycle, SOS/message delivery or acknowledgement semantics,
navigation mute semantics, the opening video/logo geometry/launcher icon, or
any key/signing configuration. This document only defines *appearance*.

## 2. Why this is mostly a theme-centralization job, not a per-screen rewrite

Confirmed by reading the code: **no screen in this app currently sets up a
custom `ThemeData`** (`app.dart`'s `MaterialApp.router` has no `theme:`); every
screen renders Flutter's default Material palette. Most widgets already
correctly reference `Theme.of(context).colorScheme.*` (route-choice card
highlight, SOS banner container, group-error banner, several error texts) —
those will **automatically** re-skin once a real dark `ColorScheme` is defined
centrally. A **small, specific set of hardcoded colors bypass the theme today**
and must be updated explicitly:

| Location | Current hardcoded value | Why it bypasses the theme |
|---|---|---|
| `create_ride_screen.dart` (`_locationError` text) | `Colors.red` | Raw color, not `colorScheme.error` (inconsistent with the avatar-error text three lines away in the same file) |
| `join_ride_screen.dart`, `waiting_room_screen.dart`, `route_choice_screen.dart` (error texts) | `Colors.red` | Same |
| `live_navigation_screen.dart` (break-message banner) | `Color(0xffffe0b2)` | Bespoke pale amber, not theme-driven |
| `route_choice_screen.dart` (`_polylineOptions`) | `Color(0xFF0B57D0)` / `Color(0xFF5F6368)` | Google's own product blue/grey — **kept exactly as-is by owner decision**; recoloring the route line risks being misread as a traffic color-code, so this row is listed for completeness only, not as work to do |
| `rider_marker_renderer.dart` (rider palette, freshness, SOS ring) | `0x0b57d0/9c27b0/00796b/ef6c00`, `2e7d32/ffa000/757575`, `d93025` | Same reason these bypass the theme (baked into a rendered bitmap, not a widget) — **also kept exactly as-is by owner decision**: the visual payoff didn't justify touching rendering code shared with rider-tracking logic |

Implementation should therefore (in this order, detailed in the forthcoming
plan): define one centralized theme → fix the handful of raw-color spots above.
No map/marker rendering code is touched in this redesign at all.

## 3. Design tokens

### 3.1 Color

| Token | Hex | Role |
|---|---|---|
| `color.bg.base` | `#020B12` | Screen background everywhere (reuses the existing opening-fallback color exactly — zero new near-black introduced) |
| `color.bg.raised` | `#17110D` | Cards, sheets, dialogs, message banners, input fills — one warm dark step above base |
| `color.border.subtle` | `#3A2A1E` | Hairline borders on unselected cards/chips/inputs |
| `color.border.focus` | `#FF9142` @ 100% | Border on a selected/focused card, chip, or text field |
| `color.text.primary` | `#FFFFFF` | Primary content text |
| `color.text.secondary` | `#B8A99C` | Secondary/muted text (subtitles, hints, timestamps) |
| `color.text.disabled` | `#6B5F56` | Disabled button/label text |
| `color.accent.gradient.start` | `#FF9142` | Primary brand gradient start (buttons, glow header rule, active icon fill) |
| `color.accent.gradient.end` | `#E8542A` | Primary brand gradient end |
| `color.accent.solid` | `#FF9142` | Non-gradient accent use: active icon color, links, focus border, chip text |
| `color.danger.gradient.start` | `#FF5A3C` | SOS alert banner/dialog gradient start |
| `color.danger.gradient.end` | `#D6301E` | SOS alert banner/dialog gradient end |
| `color.danger.solid` | `#FF6A4D` | Non-gradient danger use: error text, Resolve/Cancel-SOS button fill, destructive text |

**Map-overlay colors: unchanged.** After weighing it, the owner decided the
visual payoff of recoloring the route line and rider markers/freshness/SOS
ring didn't justify touching rendering code shared with rider-tracking logic.
The route polyline, the four rider-identity colors, the freshness rings, and
the SOS marker ring all keep their exact current values
(`0x0B57D0`/`0x5F6368` for the route; `0x0b57d0`/`0x9c27b0`/`0x00796b`/`0xef6c00`
for riders; `0x2e7d32`/`0xffa000`/`0x757575` for freshness; `0xd93025` for SOS).
No file under `rider_marker_renderer.dart` or the polyline code in
`route_choice_screen.dart` is touched by this redesign.

### 3.2 Typography

No new font is added in this phase (see §8, "deferred, needs separate
approval"). Everything uses the platform default (Roboto on Android) with this
weight/size hierarchy:

| Style | Size | Weight | Color |
|---|---|---|---|
| Display (rare — Home lockup only) | 28sp | 800 | `text.primary` / `accent.solid` for "Gether" |
| Title (screen/dialog titles) | 20sp | 700 | `text.primary` |
| Subtitle (card titles, section labels) | 16sp | 600 | `text.primary` |
| Body (default content) | 14–15sp | 400–500 | `text.primary` |
| Caption (hints, timestamps, subtitles) | 12sp | 400 | `text.secondary` |
| Button label | 14sp | 700, +0.2 letter-spacing | context-dependent |

### 3.3 Spacing, radii, elevation

- Spacing scale: 4 / 8 / 12 / 16 / 20 / 24 / 32 dp.
- Screen margin: 16dp portrait, 24dp tablet/landscape (see §6).
- Corner radius: 14dp buttons/chips, 12dp cards, 20dp top corners on sheets/dialogs, fully round icon badges.
- Borders: 1dp `border.subtle` (unselected), 1.6dp `border.focus`/`accent.solid` (selected).
- **No default Material drop shadows** (they render blue-grey and clash with a warm dark palette). Elevation is communicated by a border, a lighter fill step, or — only for the specific elements in §3.4 — a soft brand-colored glow.

### 3.4 Glow — where it is and is not allowed

Glow is the one restrained "cinematic" effect from the logo (its neon pin
outline) and is intentionally rationed:

**Allowed** (matches the approved Direction B sample):
- Primary CTA buttons (Create Ride, Join, Start Ride, Use this route, Send).
- The active/incoming SOS banner and SOS dialogs — SOS is explicitly meant to
  read as urgent; strong contrast and glow here aid recognition speed, they
  don't compete with anything since the banner floats as a distinct card above
  the map, never blended into map pixels.
- The Home/brand header's glow underline rule (the `header.glow` rule in the
  approved sample).

**Never allowed:**
- Anything drawn on or over the interactive map surface itself (route lines,
  turn instructions, rider markers) — these stay solid, high-contrast, and
  undecorated per the handoff's legibility guardrail.
- Ordinary cards, list rows, secondary/tertiary buttons, form fields, dialogs
  other than SOS.
- Per-screen decoration invented ad hoc — if a new place seems to "want" a
  glow, it doesn't get one unless it's one of the two categories above.

### 3.5 Icons

No new icon package. Material Icons (already bundled) rendered as a **duotone
pattern using Flutter's own outlined/filled variant pairs** — e.g.
`Icons.chat_bubble_outline` (inactive) → `Icons.chat_bubble` (active) — zero
new dependency:

- Inactive/default: outlined variant, `color.text.secondary` or white, on a
  `color.bg.raised` circular chip with a `border.subtle` ring (matches the
  approved sample's icon row).
- Active/selected/emphasized: filled variant, `color.accent.solid`.
- Minimum tappable size: 48×48dp circle (icon glyph itself 20–24dp inside it).
- Every icon-only control keeps its existing semantic label — no new
  icon-only affordances are introduced.

### 3.6 Buttons

| Kind | Fill | Text | Use |
|---|---|---|---|
| Primary | `accent.gradient` + glow | White, 700 | One per screen: the single most important action (Create Ride, Join, Start Ride, Use this route, Send message) |
| Secondary (outlined) | Transparent, `border.subtle` (brightens to `border.focus` on press/focus) | `text.primary` | Join Ride on Home, Cancel actions, alternate choices |
| Text/tertiary | None | `text.primary` or `accent.solid` for emphasis | Retry, Copy code, Dismiss, View rider |
| Danger (filled) | `color.danger.solid` (flat, no gradient) | White, 700 | Resolve/Cancel SOS, End ride/Leave ride confirmation — deliberately flat, not glowing, so repeated destructive actions don't compete visually with the one true "active alert" glow reserved for an *incoming* SOS |

All interactive targets are ≥48dp in both dimensions.

### 3.7 Backgrounds

Exactly **one** reusable ambient background treatment, used only on
form/pre-ride screens: a single soft radial glow (`color.accent.gradient.start`
at ≤6% opacity, centered low/off-screen, large soft-edged radius) anchored
behind ordinary content, suggesting the logo's horizon/sunrise without
depicting it literally. Applied to: Home, Create Ride, Join Ride, Waiting Room.
**Not** applied to: Live Navigation (the map is the background), any dialog,
any bottom sheet, or Route Choice's map view (only its non-map chrome may use
plain `color.bg.base`).

## 4. Screen-by-screen behavior

- **Home**: `bg.base` + the one ambient glow treatment; centered brand lockup
  ("Ride" white / "Gether" `accent.solid`, Display style); Create Ride
  (primary, glow) and Join Ride (secondary) stacked with 16dp gap.
- **Create Ride / Join Ride**: same background treatment; `TextField`s get a
  centralized `InputDecorationTheme` (`bg.raised` fill, `border.subtle`,
  `border.focus` on focus, `text.secondary` label/hint); autocomplete
  suggestions render as a `bg.raised` card with divided rows instead of bare
  `ListTile`s on the default surface; the avatar preview ring uses
  `accent.solid` once a photo is set; **all** error text (location, avatar,
  ride-creation) consistently uses `color.danger.solid` instead of the current
  mixed `Colors.red`/`colorScheme.error`.
- **Route choice**: `ChoiceChip`s and route cards use the token system exactly
  as in the approved sample; the floating "Tap a route…" instruction card
  moves from Flutter's default (light) `Card` to `bg.raised`; **polyline
  colors are unchanged** (owner decision — recoloring the route line risks
  being misread as a traffic color-code).
- **Waiting room**: gets real structure for the first time — destination and
  share-code in a `bg.raised` card, rider list as rows (leader gets a small
  `accent.solid` tag) instead of bare `Text` lines, Start Ride as the primary
  button. This is a layout upgrade, not a new information architecture — no
  new data is shown that isn't already there today.
- **Live ride session shell**: "Ride finished"/"No route yet" fallback
  scaffolds adopt `bg.base`/token buttons; the exit confirmation dialog adopts
  `bg.raised` + danger-solid destructive action.
- **Live navigation**: map surface and its Google-owned chrome are untouched;
  SOS banner keeps the danger-gradient-plus-glow treatment from the approved
  sample (Acknowledge/Resolve/View rider become token buttons); message banner
  moves off the hardcoded pale-amber to `bg.raised` with `accent.solid` coffee
  icon for breaks; bottom status/diagnostics card becomes `bg.raised`;
  bottom action bar's SOS/Message/Mute/End controls become the duotone icon
  chips from §3.5; SOS hold dialog and message composer sheet adopt
  `bg.raised` sheets, token buttons/chips, and the 120-character limit is
  unchanged.
- **Android Auto**: only the 4 action-strip icons (SOS/Message/Mute/End
  navigation) may be revisited for visual consistency with the new icon
  language *if* that's approved separately — the car surface's own templates,
  layout, and interaction/lifecycle are entirely out of scope, per the
  handoff. No car-side change is assumed by default in this spec.

## 5. Motion

- Durations: 150ms (micro, e.g. chip/border color change), 220ms (standard,
  e.g. sheet/dialog open), 320ms (route/mode transitions).
- Easing: standard Material `easeInOutCubic`-equivalent; no bounce/overshoot.
- The only glow **animation** is a slow (~1.6s), low-amplitude pulse on an
  active/unacknowledged SOS banner — everywhere else glow is static.
- Reduced motion (`MediaQuery.disableAnimations`): all of the above collapse
  to instant/no-animation state changes; this already matches how the opening
  experience itself handles reduced motion today, so the same pattern is
  reused, not invented.

## 6. Responsive rules (phone portrait / tablet landscape)

- Screen margins: 16dp phone, 24dp tablet.
- Forms (Create/Join/Waiting room): single column up to 600dp width; two-column
  layout (fields | avatar picker) above that, matching existing breakpoints
  already implied by the app's tablet support.
- Route choice / Live navigation: map always fills available space; the
  bottom route-card strip and action bar remain a fixed-height horizontal
  band on both form factors — only their available width changes.
- Dialogs/sheets: capped at 440dp width on tablet (centered), full-width minus
  margins on phone — this mirrors the existing diagnostics-card
  `maxWidth: 760` / `maxHeight: 72%` pattern already in
  `live_navigation_screen.dart`, generalized to the new sheet/dialog styling.

## 7. Accessibility

- Minimum contrast: `text.primary` (white) on `bg.base`/`bg.raised` exceeds
  WCAG AA for both normal and large text; `text.secondary` on `bg.raised`
  checked ≥ 4.5:1; `color.danger.solid`/`color.accent.solid` on `bg.base`
  checked ≥ 4.5:1 for text use (verified during implementation with actual
  rendered contrast, not just visual judgement).
- All touch targets ≥48×48dp (§3.6).
- Text scaling: no fixed-height text containers; verified up to at least
  200% platform text scale during the manual regression pass.
- Every icon-only or icon-plus-color-only state (freshness ring, SOS marker)
  keeps its existing text/semantic label as the primary indicator — color is
  never the only signal.
- Reduced-motion behavior in §5 is mandatory, not optional.

## 8. Asset list

- **No new assets required.** Reuses the existing three branding files
  unchanged (`ridegether_intro.mp4`, `ridegether_logo.png`,
  `ridegether_app_icon.png`) and Flutter's bundled Material Icons font
  (`uses-material-design: true`, already in `pubspec.yaml`).
- **Deferred, needs separate approval before adding:** a custom geometric
  display font matching the logo's wordmark, for the Display/Title styles in
  §3.2. This would be a new dependency (a bundled font asset) and must go
  through the guardrail's license/binary-size/maintenance disclosure and an
  explicit approval — not assumed as part of this spec.

## 9. Acceptance criteria

- A single centralized `ThemeData` exists and every scoped screen consumes it
  via `Theme.of(context)` — no remaining hardcoded `Colors.*`/raw hex values
  in Flutter widget code from the table in §2.
- No map or marker rendering code is touched: `rider_marker_renderer.dart`
  (rider palette, freshness colors, SOS ring) and `route_choice_screen.dart`'s
  polyline colors are byte-for-byte unchanged, including rider-marker
  assignment logic and freshness computation.
- Every button/icon/card/sheet/dialog on the nine audited screens matches
  §3.3–§3.7; glow appears only where §3.4 allows it.
- Phone-portrait and tablet-landscape screenshots exist for every state listed
  in the §4 inventory and match the approved Direction B sample's character.
- All baseline functionality (routing, Places, navigation, Realtime, SOS,
  messages, mute, Android Auto) is unchanged; the full baseline
  (`flutter analyze`, `flutter test`, the 29-test native suite, and a Java 21
  release build via `ridegether_v2\scripts\build-android.ps1 -Mode release`)
  passes at the end of every phase.
- Accessibility checks in §7 pass.
- Changes are organized into the small, reviewable commits defined in the
  implementation plan (written only after this spec is approved).

## 10. Resolved review items

1. **Dark-only and the extracted palette being authoritative** (§1) — proceeding
   on both assumptions; not contested when this spec and the map-color
   question were reviewed.
2. **Map-overlay recoloring** — resolved twice: rider-marker colors were
   briefly approved, then withdrawn along with the route line. **No map or
   marker colors change in this redesign at all.**
3. **Android Auto icons** — no action-strip icon changes unless separately
   approved; not contested, so this conservative default stands.
4. No further pull-backs or expansions were requested for the §4
   screen-by-screen behavior.

This spec is approved. Next: the phased implementation plan.
