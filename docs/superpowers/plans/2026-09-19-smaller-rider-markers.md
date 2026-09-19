# Smaller Rider Markers Implementation Plan

**Goal:** Reduce remote-rider markers so they cover less of the route while
keeping profile photos or initials, the short name, freshness state, and SOS
state readable on both the phone and tablet.

**Scope:** This is Step 2, after SOS and group messages. The current rider
continues to use Google's navigation arrow and is not rendered as a RideGether
marker.

## Design

- Keep the sharp 96 x 122 source bitmap and register it at a 2.0 image pixel
  ratio, producing a 48 x 61 logical-pixel marker on the map.
- This is close to Google's compact 42 x 52 logical-pixel custom-marker sample
  and avoids Android treating the source pixels as 96 x 122 logical pixels.
- Keep initials, name text, freshness stroke, white border, and padding at the
  existing source resolution.
- Keep SOS styling inside the same 48 x 61 logical footprint using a red border and
  compact badge.
- Keep the existing marker anchor and movement interpolation unless device
  testing reveals an alignment regression.

## Implementation

1. Update the overlay contract test to require an image pixel ratio of 2.0.
2. Register the existing source bitmap at 2x while keeping grapheme-safe
   initials and avatar fallback behavior.
3. Render live, delayed, stale, and SOS variants at the same dimensions.
4. Run renderer, overlay, group-riding, and full Flutter tests plus analysis.
5. Build and install on the Galaxy tablet and Android phone.
6. Compare photo, initials, label, freshness, and SOS states at normal
   navigation zoom and adjust only if readability fails.

## Acceptance criteria

1. Every remote-rider source bitmap remains exactly 96 x 122 and is displayed
   at 48 x 61 logical pixels.
2. The marker covers visibly less of the route than the current 96 x 122
   logical-pixel rendering.
3. Photos, initials, short names, freshness states, and SOS state remain clear.
4. The marker position and movement animation remain aligned with the rider.
5. The current rider is still represented only by Google's navigation arrow.
