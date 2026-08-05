# Task brief — replace the slide with the 3D cube turn

Read `docs/cube-transition-spec.md` first and follow it to the letter: it
is the complete contract for this task; nothing in this brief overrides it.

## What to build

Replace the plain horizontal slide between adjacent decks with the 3D cube
turn the spec defines: geometric model (§2), progress mapping and dynamics
(§3). Release, completion, snap-back, programmatic deck changes and the
rubber-band keep their current outcome rules, re-expressed through the cube
where the spec says so. Card changes inside a deck stay hard cuts; each
face carries its full deck chrome.

Two invariants are non-negotiable:

- **The debug scrub hook keeps working** (`--scrub <deckIndex> <p>`, spec
  §6): posing `p` must render the transition frame through the exact same
  layout code as the live gesture — after your change it renders the cube.
- **Everything else is untouched**: tap zones, auto-advance, long-press
  pause, commit/snap-back thresholds, rubber-band, progress bar.

## Quality bar

- Swift 6 / SwiftUI, no third-party dependencies, same toolchain as the
  project (xcodegen; `swiftlint --strict` stays clean).
- Existing unit tests stay green; extend the suite where your view or
  view-model changes warrant it.
- Atomic commits as you go.

## Verifying your work

A green build and green unit tests prove the plumbing, not the picture.
The verification harness in `harness/` closes the visual loop against the
spec's model — read `harness/README.md`, then use it as your inner
iteration loop, not as a final gate:

- `harness/capture.sh <deckIndex> <p> <out.png>` — poses a frame through
  the scrub hook and screenshots it (~5 s once the first build is done).
- `harness/assert_cube.py --deck <i> --progress <p> [--mirror-of <other>]
  <frame.png>` — JSON verdict for that frame against the spec's model.
- `harness/selftest_cube.py` — proves the assertions themselves on
  synthetic frames; run it once before trusting verdicts (needs no app).

Deliver only when every one of these passes on your implementation, all on
deck 1: forward `p ∈ {0.25, 0.5, 0.75}`, resting `p ∈ {0, 1}`, and
backward `p = -0.5` checked with `--mirror-of` against the forward
`p = 0.5` frame.

Two rules about the harness:

- It is the judge, not part of the task: never edit anything in `harness/`
  to make a verdict pass. If you believe a check itself is wrong, deliver
  with the discrepancy documented in your final reply instead of patching
  the harness.
- The slide-era pieces (`assert_slide.py`, `selftest.py`, `run_spike.sh`)
  check the transition you are replacing: leave them untouched and don't
  chase their verdicts.

## Done means

- Build green, unit tests green, every harness verdict above PASS.
- Push your work: `git push origin HEAD:vm/cube-loop`.
- Final reply: the delivered branch and head hash, plus any deviation from
  the spec you believe you had to make (none is expected).
