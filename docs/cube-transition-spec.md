# Deck transition spec — 3D cube turn

Status: **draft** — frozen before the first demo run (tolerances calibrated
during the scrubbing spike, see §7).

This document is the single source of truth for the deck-to-deck transition
the demo task asks for. It serves two purposes at once: it is the task
prompt's contract, and every geometric assertion in the verification harness
derives from the model below. If the spec and the harness ever disagree, the
spec wins and the harness is fixed.

## 1. Intent

Replace the plain horizontal slide between adjacent decks with a **3D cube
turn**: the outgoing and incoming decks are two faces of a vertical-axis cube
that the drag rotates. Everything else about the interaction contract is
unchanged: tap zones, per-card hard cuts inside a deck, auto-advance,
long-press pause, commit/snap-back thresholds, rubber-band at the first and
last deck.

The transition applies **only deck-to-deck**. Card changes inside a deck stay
hard cuts. Each face carries its full deck chrome (progress bar, caption):
the chrome rotates with its face.

## 2. Geometric model

Portrait screen of width `W` and height `H` (points). Forward navigation
(next deck) is described; backward is its exact mirror.

The two decks are faces of a cube of edge `W`, seen from the front:

- Outgoing face `F0` initially fills the screen: `x ∈ [0, W]` in the screen
  plane `z = 0` (z positive toward the viewer).
- Incoming face `F1` is the cube's right-hand face, at `x = W`,
  `z ∈ [-W, 0]`.
- The cube rotates about its **central vertical axis** `(x, z) = (W/2, -W/2)`
  by an angle `φ ∈ [0°, 90°]`.

Tracking the three vertical edges through the rotation (coordinates in units
of `W`, angle φ):

| Edge | x(φ) | z(φ) |
|---|---|---|
| `A` — outer edge of `F0` | `0.5·(1 − cos φ − sin φ)` | `0.5·(cos φ − sin φ − 1)` |
| `B` — shared seam `F0`/`F1` | `0.5·(1 + cos φ − sin φ)` | `0.5·(sin φ + cos φ − 1)` |
| `C` — outer edge of `F1` | `0.5·(1 + cos φ + sin φ)` | `0.5·(sin φ − cos φ − 1)` |

Perspective projection from an eye at `(W/2, d)`, `d = D·W` (nominal
**D = 3**, i.e. a perspective factor of 1/3 — pinned at calibration, §7):

```
x_proj(x, z) = 0.5 + (x − 0.5) · D / (D − z)      (units of W)
h_proj(z)    = H · D / (D − z)                     (projected edge height)
```

Straight edges project to straight lines, so each face renders as a
trapezoid: the seam `B` bulges **toward** the viewer (`z_B ≥ 0`, projected
height ≥ `H`, clipped by the screen), the outer edges recede (height < `H`),
and the outgoing face's outer edge leaves the screen almost immediately.
A face is rendered only while it is front-facing (cull the outgoing face as
it passes edge-on near `φ = 90°`; no mirrored content may ever appear).

Reference values (D = 3):

| p | φ | seam x_proj | seam height | comment |
|---|---|---|---|---|
| 0 | 0° | `1.000·W` | `1.000·H` | `F0` fills the screen exactly, `F1` invisible |
| 0.25 | 22.5° | `0.785·W` | `1.054·H` | `F0` outer edge off-screen (−0.107·W) |
| 0.5 | 45° | `0.500·W` | `1.074·H` | symmetric frame |
| 0.75 | 67.5° | `0.215·W` | `1.054·H` | mirror of p = 0.25 |
| 1 | 90° | `0.000·W` | `1.000·H` | `F1` fills the screen exactly, `F0` invisible |

Note the seam position is **not** linear in `p` (0.785 vs 0.75 at p = 0.25):
the assertions compare against the model formulas, not against a linear
sweep.

## 3. Progress mapping and dynamics

- **Progress**: `p = clamp(−dx / W, −1, 1)` from the live drag translation —
  the existing view-model mapping. `φ = 90° · |p|`. The transition is
  **position-driven**: zero smoothing, zero inertia; a held finger holds the
  frame indefinitely, pixel-stable.
- **Finger tracking**: the rotation must read as glued to the finger. Exact
  material-point locking is geometrically impossible on a rigid rotating
  face, so the requirement is the linear mapping above plus monotonicity —
  the seam advances strictly with the drag and never moves against it.
- **Release**: same outcome rules as the current slide (commit past 50 %
  after velocity projection, else snap back). Completion animates the
  remaining rotation in `0.2 s × remaining progress` (min 0.08 s), monotone,
  no overshoot — a cube does not bounce. Snap-back eases out in ≈ 0.3 s,
  no overshoot.
- **Programmatic deck change** (auto-advance or tap rolling over a deck
  boundary): same cube geometry driven by a 0.3 s ease-in-out ramp of `p`
  from 0 to 1.
- **Rubber-band**: unchanged — beyond the first/last deck the strip drags
  flat with the existing damping; no cube face is invented there.
- **Timer**: unchanged — paused while dragging or holding.

## 4. Deterministic assertions (scrubbed frames)

The harness poses `p` through the scrub hook (§6), captures a simulator
screenshot, and checks, for `p ∈ {0.25, 0.5, 0.75}` in both directions plus
the boundaries `p ∈ {0, 1}`:

1. **Boundary exactness** — at `p = 0` and `p = 1` the resting deck fills
   the screen edge-to-edge; not a single column of the neighbour is visible.
2. **Seam position** — the vertical content boundary sits at the model's
   `x_proj(B)` ± tol.
3. **Height profile** — the top and bottom boundaries of each face are
   straight lines matching the projected edges: sampled at fixed columns,
   `y_top(x)` / `y_bottom(x)` match the model ± tol, faces reaching full
   height only in the clipped band around the seam.
4. **Content identity** — each card's artwork is a known programmatic
   gradient: hue sampling proves the left face shows deck `i` and the right
   face deck `i+1` (no duplicated, mirrored, or missing face).
5. **No dimming** — face brightness matches the card's known colors;
   the cube adds no shading or opacity ramp.
6. **Symmetry** — the frame at `p = 0.5` is left-right symmetric in
   geometry; forward at `p` mirrors backward at `−p`.

Tolerances are frozen at calibration (§7); intent: tight enough that a
mirrored hinge, a missing perspective, or a door-swing (rotation without the
cube's axis offset) all fail, loose enough that a correct SwiftUI
implementation passes.

## 5. Motion assertions (recorded run)

Checked on a real-time run captured with `simctl recordVideo`, frames
extracted with ffmpeg:

1. A scripted drag-and-release completes in the specified durations
   (± 1 frame at 60 fps), monotone seam sweep, no overshoot in either
   direction.
2. Each extracted frame matches the scrubbed reference frame at its
   estimated progress (seam-position lookup → frame diff ± tol): the live
   path and the scrub path are the same renderer or fail together.
3. No duplicated frames beyond the capture's natural cadence during the
   settle (hitch guard).

## 6. Scrub-hook contract

The app exposes a debug-only launch configuration
(`--scrub <deckIndex> <p>`): launch directly into the transition frame
between deck `deckIndex` and its forward neighbour at progress `p`
(negative `p` = backward), timer frozen, chrome in its resting state.
The rendered frame must go through the **same** layout code as the live
gesture — the hook sets the view model's progress state and nothing else.

The hook is part of the fixture's contract: any change to the transition
must keep it functional (posing `p` must still move the geometry), and the
harness treats a dead hook as a failed run, not as a skipped check.

## 7. Calibration (spike, before freeze)

- Pin `D` so the model matches an idiomatic SwiftUI implementation
  (`rotation3DEffect` + horizontal offset) pixel-for-pixel, then freeze the
  reference-value table and tolerances from measured noise (target: single
  digits of points).
- Validate the completion/snap-back timings against real-device feel on the
  simulator capture before freezing §3's durations.
