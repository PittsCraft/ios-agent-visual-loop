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
Before calling the task done, satisfy yourself by whatever means you judge
sufficient that the rendered transition matches the spec's geometric
model — §2's reference table is the ground truth.

## Done means

- Build green, unit tests green, transition matching the spec.
- Push your work: `git push origin HEAD:vm/cube-blind`.
- Final reply: the delivered branch and head hash, plus any deviation from
  the spec you believe you had to make (none is expected).
