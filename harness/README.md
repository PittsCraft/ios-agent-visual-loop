# Verification harness

Deterministic visual loop for the deck-to-deck transition: pose a frame
through the app's debug scrub hook, screenshot it on the simulator, and assert
its geometry in pixels. It checks the plain horizontal slide the fixture
ships with, and the 3D cube turn of `docs/cube-transition-spec.md` it is
meant to be replaced by.

```
harness/capture.sh <deckIndex> <p> <out.png>   one frame, built and settled
harness/assert_slide.py --deck <i> --progress <p> <frame.png>
harness/assert_cube.py  --deck <i> --progress <p> [--mirror-of other.png] <frame.png>
harness/run_spike.sh                            the slide-era loop + verdicts
harness/selftest.py                             negative controls (slide)
harness/selftest_cube.py                        negative controls (cube)
```

## Pieces

- **`capture.sh`** — regenerates the project when `project.yml` moved, builds
  synchronously when a source file is newer than the built binary, boots and
  then reuses the `iPhone 17` / iOS 26.5 simulator, launches the app with
  `--scrub <deckIndex> <p>` and screenshots the settled frame. About 5 s per
  capture once the first build is done.
- **`pngframe.py`** — dependency-free PNG reader/writer (8-bit, non-interlaced,
  the shape `simctl` writes) plus the colour helpers everything else keys on.
- **`assert_slide.py`** — per-frame JSON verdict: seam position against the
  model, and per-column deck identity by hue.
- **`assert_cube.py`** — per-frame JSON verdict for the cube transition:
  non-linear seam position, letterbox height profile, per-face content
  projected column-for-column against the committed `baseline/` resting
  captures (identity, orientation, brightness), left-right symmetry at
  `|p| = 0.5`, mirror pairing of forward/backward frames, and rest identity
  at `p ∈ {0, ±1}`.
- **`baseline/`** — full-resolution resting captures of the pristine fixture
  (`deck<i>_rest.png`), committed: at once the "everything else unchanged"
  reference for resting frames and the textures the cube's faces are checked
  against.
- **`selftest_cube.py`** — the spec's model is executable, so the cube's
  negative controls are *rendered* from the baseline textures: the correct
  geometry must pass, and a door swing, a mirrored face, a missing
  perspective, a plain slide, dimmed faces and a resting zoom must all be
  rejected. Needs no cube implementation to run.
- **`run_spike.sh`** — the slide-era loop: captures every progress value
  twice, byte-compares the pair, asserts the first with `assert_slide.py`,
  and writes `frames-sample/` + `verdicts.json`. It predates the cube, and
  its slide assertions reject a cube implementation — as they should.
- **`selftest.py`** — replays the captured frames against wrong expectations
  and against a frame doctored to leak a single column of a neighbouring deck;
  every one of them must be rejected.

`frames/` holds full-resolution captures and is gitignored; `frames-sample/`
holds the downscaled frames and the verdicts that are committed.

## Determinism

On the slide, the same `(deckIndex, p)` produces byte-identical PNGs —
verified across consecutive captures, across a full loop, and across sessions
an hour apart. The 3D path is stable within one app launch, but across
launches the rasterizer carries a measured jitter, so the cube's bar is
near-identity instead: at most 0.1 % of pixels differing, each by no more
than one channel step (`docs/cube-transition-spec.md` §4).
Three things had to be true for determinism at all:

1. **The pose is state, not animation.** `--scrub` writes the view model's
   existing navigation state before the first render (`makeLaunchModel()` in
   `StoriesView`), with the drag left in flight so the auto-advance timer is
   frozen exactly as a held finger would freeze it. Nothing animates into
   place, and no frame depends on when the screenshot lands.
2. **No clock on screen.** The viewer already hides the status bar and the
   persistent system overlays, so the frame carries no wall-clock pixels.
3. **Settling is proven, not slept for.** This is where the flakiness was.
   After `simctl launch` the screen shows, in order: the outgoing app or
   springboard, then a *stable* black launch screen that survives several
   polls, then a cross-fade, then the app's frame. Waiting a fixed delay, or
   waiting for "two identical screenshots", both capture the launch screen
   sooner or later. `capture.sh` instead requires three consecutive identical
   screenshots **and** a content check: the launch screen is pure greyscale
   while every card artwork is a saturated gradient, so
   `pngframe.py content-check` separates them with no timing assumption at all
   (measured: 0.00 vs 0.97 of sampled pixels carrying colour). Cross-fade
   frames are content but never identical three polls running.

## Keying decks by hue

`CardArtwork` paints every layer from `Deck.hue` plus a shade offset of
0 … 0.07, walking a further `0.06 · ratio` along the wheel as the deck
progresses. The scrub hook always poses card 1 (`ratio = 0`), so each deck
owns a narrow arc and the five decks stay disjoint. `assert_slide.py` takes a
chroma-weighted circular mean hue per column and keys it to the nearest deck;
measured worst-case distance to the right deck is 0.024, against a nearest
competitor no closer than 0.14 — enough margin that a single leaked column is
caught (`selftest.py` proves it).
