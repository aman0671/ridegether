# Android Auto Rider Marker Size Design

**Date:** 2026-11-16
**Status:** Proposed for approval
**Roadmap amendment:** RG-043

## Intent

Make remote-rider markers on Android Auto occupy approximately the same visual
footprint as the existing phone-map markers. Preserve the avatar or initials,
name label, freshness ring, and SOS emphasis.

## Constraints

- Do not change phone marker size or appearance.
- Do not change rider data, location updates, animation, authentication,
  backend contracts, or Android Auto shared-runtime ownership.
- Keep one marker bitmap renderer; adjust only its Android Auto display scale.
- Validate on DHU because identical bitmap dimensions can appear at different
  physical sizes across the phone and car map surfaces.

## Approaches

1. **Android Auto-specific image density (selected).** Parameterize the marker
   image pixel ratio, retain the existing phone value, and use a calibrated
   higher ratio for Android Auto. This changes only the car marker footprint
   and keeps the same sharp bitmap and visual states.
2. **Separate smaller Android Auto bitmap renderer.** Rejected because it
   duplicates layout constants and risks phone/car appearance drift.
3. **Globally shrink the marker bitmap.** Rejected because the phone marker is
   already acceptable and must remain unchanged.

## Proposed behavior

- Phone marker registration remains at the existing `2.0` image pixel ratio.
- Android Auto begins at a `3.0` image pixel ratio, reducing the current car
  footprint by roughly one third while preserving bitmap detail.
- The ratio is an explicit constructor value owned by the Android Auto
  projection, not inferred from authentication, display secrets, or native
  state.
- Add focused tests proving phone uses `2.0`, Android Auto uses `3.0`, and the
  two overlays remain independent.
- Compare the resulting DHU marker against the phone marker at a comparable map
  zoom. If the DHU remains materially different, adjust only the Android Auto
  constant and rerun the same tests and visual check.

## Success criteria

- Android Auto rider marker appears approximately the same size as its phone
  counterpart at comparable zoom.
- Phone marker appearance is unchanged.
- Avatar/initials, label, freshness, and SOS state remain legible.
- Focused overlay/projection tests and affected Flutter tests pass.
- No backend, production, version, release, commit, or push action occurs as
  part of this change.
