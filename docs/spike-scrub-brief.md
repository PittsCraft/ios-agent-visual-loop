# Spike brief — deterministic scrubbing loop on the current fixture

Goal: close the deterministic visual-verification loop end-to-end on the
**current plain-slide transition**, before any cube work exists. The
deliverables are the scrub hook, the capture pipeline, and the first
geometric assertions — the infrastructure the demo task will later be
judged with.

Read `docs/cube-transition-spec.md` first: its §6 is the hook contract you
are implementing; the rest is context for what this harness will eventually
check. Do **not** implement the cube — the plain slide stays as is.

## 1. Scrub hook (app change, DEBUG-only)

- Launch arguments: `--scrub <deckIndex> <p>` with `p ∈ [-1, 1]` (negative =
  toward the previous deck). The app launches directly into the transition
  frame: current deck `deckIndex`, drag progress `p`, timer frozen
  (held-drag semantics), chrome in its resting state.
- The rendered frame must go through the **exact same layout code** as a
  live gesture: the hook sets the view model's existing state and nothing
  else. No parallel rendering path, no animation on launch.
- Keep `StoriesViewModel`'s public API unchanged for normal use; the hook
  may add a DEBUG-gated entry point. Add unit tests for the hook state.

## 2. Capture pipeline (`harness/capture.sh`)

- `harness/capture.sh <deckIndex> <p> <out.png>`: build if needed (xcodegen
  + xcodebuild, iPhone 17 / iOS 26.5 simulator, headless), install, launch
  with the scrub arguments, wait for a stable frame, `simctl io screenshot`.
- Synchronous xcodebuild only, no background jobs. Reuse the booted
  simulator across calls; keep per-capture latency low after the first
  build.
- **Determinism is the product**: the same `(deckIndex, p)` must produce
  pixel-identical PNGs across two consecutive captures (byte-compare or
  pixel-diff = 0). If anything nondeterministic shows up (status bar,
  overlays, timing), eliminate it at the source and document the fix.

## 3. Assertions on the plain slide (`harness/assert_slide.py`)

For the current slide the expected geometry at progress `p` is exact:

- The vertical boundary between deck `i` and deck `i+1` sits at
  `x = (1 − p) · W` (mirror for negative `p`).
- Left of the boundary: deck `i` content; right of it: deck `i+1`. Decks
  have distinct programmatic hues — read the artwork code to key them.
- At `p = 0` and `p = 1` the resting deck fills the screen edge-to-edge;
  not a single column of a neighbour is visible.

Implement pixel-based checks (hue sampling per column band, boundary
localisation within a few px), producing a JSON verdict per frame.

## 4. Run and report

- Full loop for `p ∈ {0, 0.25, 0.5, 0.75, 1}` forward from deck index 1,
  plus `p = -0.5` (backward). Two captures each for the determinism check.
- Commit downscaled sample frames under `harness/frames-sample/`.
- Report measured boundary positions vs expected, the determinism results,
  and any flakiness you observed and how you removed it.

## Process rules

- Work in this clone; start from an up-to-date `origin/main`
  (`git pull --ff-only origin main`). Commit as you go, author
  `Pierre Mardon <pierre.mardon@gmail.com>`.
- Build + full unit-test suite green before you conclude; swiftlint clean
  with the repo config.
- Never mention any social-media app, product, or brand anywhere.
- Final reply = data for an orchestrator, not prose: last commit hash, one
  line of status, then the measured numbers (boundary px vs expected,
  determinism pass/fail per p).
- Then push your work: `git push origin main:vm/spike-scrub`.
