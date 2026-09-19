# Smaller Rider Markers Implementation Plan

**Goal:** Reduce remote-rider markers so they cover less of the route while
keeping profile photos or initials, the short name, freshness state, and SOS
state readable on both the phone and tablet.

**Scope:** This is Step 2, after SOS and group messages. The current rider
continues to use Google's navigation arrow and is not rendered as a RideGether
marker.

## Design

- Reduce the bitmap from 96 x 122 to 72 x 92.
- Use a 72 px avatar area and 20 px name area.
- Scale initials, name text, freshness stroke, white border, and padding
  proportionally.
- Keep SOS styling inside the same 72 x 92 footprint using a red border and
  compact badge.
- Keep the existing marker anchor and movement interpolation unless device
  testing reveals an alignment regression.

## Implementation

1. Update the renderer test to expect 72 x 92 and confirm it fails first.
2. Scale the renderer constants and keep grapheme-safe initials and avatar
   fallback behavior.
3. Render live, delayed, stale, and SOS variants at the same dimensions.
4. Run renderer, overlay, group-riding, and full Flutter tests plus analysis.
5. Build and install on the Galaxy tablet and Android phone.
6. Compare photo, initials, label, freshness, and SOS states at normal
   navigation zoom and adjust only if readability fails.

## Acceptance criteria

1. Every remote-rider bitmap is exactly 72 x 92.
2. The marker covers visibly less of the route than the current 96 x 122 image.
3. Photos, initials, short names, freshness states, and SOS state remain clear.
4. The marker position and movement animation remain aligned with the rider.
5. The current rider is still represented only by Google's navigation arrow.
