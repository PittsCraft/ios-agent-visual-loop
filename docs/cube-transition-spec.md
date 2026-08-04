# Deck transition spec — 3D cube turn

Status: **frozen (geometry)** — D was pinned at calibration on 2026-08-04
(§4).

This document is the single source of truth for the deck-to-deck transition
the demo task asks for: it is the complete contract for that transition, and
the geometric model below is the ground truth.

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

Perspective projection from an eye at `(W/2, d)`, `d = D·W`, **D = 3**
(pinned at calibration, §4):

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
| 0 | 0° | `1.0000·W` | `1.0000·H` | `F0` fills the screen exactly, `F1` invisible |
| 0.25 | 22.5° | `0.7852·W` | `1.0539·H` | `F0` outer edge off-screen (−0.107·W) |
| 0.5 | 45° | `0.5000·W` | `1.0742·H` | symmetric frame |
| 0.75 | 67.5° | `0.2148·W` | `1.0539·H` | mirror of p = 0.25 |
| 1 | 90° | `0.0000·W` | `1.0000·H` | `F1` fills the screen exactly, `F0` invisible |

Note the seam position is **not** linear in `p` (0.7852 vs 0.75 at p = 0.25):
the model formulas and the reference table above are the ground truth, not a
linear sweep.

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

## 4. Calibration (done 2026-08-04)

`D = 3`, §2's reference table and the projected edge heights were pinned by
calibration on 2026-08-04, on iPhone 17 / iOS 26.5.
