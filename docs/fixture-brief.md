# Fixture brief — "Postcards" stories viewer

Authoring brief for the fixture app. The app is a stage set: it exists so that
animation/transition tasks can be given to coding agents later. Keep it small,
clean, and finished-feeling. Once validated it is frozen and tagged.

## What to build

A SwiftUI iOS app named **Postcards**: a full-screen, horizontal, images-only
stories viewer.

- **Content**: 5 "decks" (stories), each holding 3–5 full-screen image cards.
  All images are generated programmatically (layered gradients + large index
  label like "2 · 3", distinct hue per deck) — zero bundled or downloaded
  assets, zero licensing surface.
- **Within a deck**: tap right third = next card, tap left third = previous
  card; segmented progress bar at the top (one segment per card, current one
  animating); auto-advance after 5 s; long-press pauses the timer and hides
  the chrome.
- **Between decks**: horizontal interactive drag (edge-to-edge pan). The
  transition between adjacent decks is a **plain horizontal slide** driven by
  an explicit progress value in [-1, 1] derived from the drag translation
  (snap back under 50 %, complete beyond, with velocity taken into account).
  Model that progress as first-class observable state, not as a hidden
  implementation detail of a TabView — do NOT use `TabView(.page)` for the
  deck-to-deck navigation.
- **End of deck**: advancing past the last card moves to the next deck;
  going back before the first card moves to the previous deck's last card.
  First/last deck clamp with a rubber-band.

## Architecture and quality bar

- Swift 6 / SwiftUI, no third-party dependencies, iOS 26 SDK, iPhone-only,
  portrait-only.
- Project generated with **xcodegen** (`project.yml` committed, `.xcodeproj`
  gitignored). Scheme `Postcards`, plus a unit-test target `PostcardsTests`.
- Navigation/progress logic (deck index, card index, timer, drag progress
  reduction) lives in an observable view model, unit-tested: aim for a
  focused suite (~10–15 tests) covering card/deck advancing, clamping,
  snap thresholds, and pause behaviour. No UI tests, no snapshot tests.
- App code ≤ ~1000 lines. swiftlint clean with the repo config if present.
- The app must build and the test suite must pass on the iPhone 17 simulator
  (iOS 26.5) before you conclude. Run every xcodebuild synchronously — no
  background jobs. You may boot the simulator, install and screenshot the app
  to sanity-check the UI.

## Process rules

- Work directly in this repository clone; commit as you go with clear
  messages, author `Pierre Mardon <pierre.mardon@gmail.com>`.
- When done: run build + full test suite one last time, then reply with the
  final commit hash and a one-line status. Your final reply is data for an
  orchestrator, not prose for a human.
- Then push your work to the share remote: `git push origin main:vm/fixture`.
- Never mention any social-media app, product, or brand anywhere (code,
  comments, commits, docs). Postcards is its own thing.
