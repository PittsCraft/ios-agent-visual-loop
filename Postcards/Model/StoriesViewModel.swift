import CoreGraphics
import Foundation
import Observation

/// Owns every piece of navigation state for the viewer: which deck is on
/// screen, which card inside it, how far the auto-advance timer has run, and
/// how far the deck-to-deck drag has travelled.
///
/// `dragProgress` is deliberately first-class observable state in [-1, 1]:
/// `0` is "deck `deckIndex` fills the screen", `+1` is "the next deck fills
/// the screen", `-1` is "the previous deck fills the screen". Views read it to
/// place the horizontal strip; nothing about the transition is hidden inside a
/// container view.
@MainActor
@Observable
final class StoriesViewModel {

    /// What a finished drag should do.
    enum DragOutcome: Equatable {
        case snapBack
        case next
        case previous
    }

    /// A programmatic deck change — auto-advance or a tap rolling over a
    /// deck boundary. Instead of a hard cut, the cube turn ramps
    /// `dragProgress` to ±1 (spec §3) before the deck actually switches.
    enum DeckRoll: Equatable {
        case forward
        case backward
    }

    /// Seconds a card stays on screen before auto-advancing.
    static let cardDuration: TimeInterval = 5
    /// Fraction of the screen a drag must cover (after velocity projection) to commit.
    static let commitThreshold: Double = 0.5
    /// How far ahead the release velocity is projected, in seconds.
    static let velocityProjection: TimeInterval = 0.2
    /// Damping applied when dragging past the first or last deck.
    static let rubberBandFactor: Double = 0.3
    /// Seconds the programmatic deck-roll ramp of `dragProgress` takes.
    static let rollDuration: TimeInterval = 0.3
    /// Seconds per unit of remaining progress when a committed drag completes.
    static let completionUnitDuration: TimeInterval = 0.2
    /// Shortest a committed drag's completion animation may run.
    static let completionMinimumDuration: TimeInterval = 0.08
    /// Seconds a snapped-back drag takes to ease home.
    static let snapBackDuration: TimeInterval = 0.3

    let decks: [Deck]

    private(set) var deckIndex: Int = 0
    private(set) var cardIndex: Int = 0
    private(set) var cardElapsed: TimeInterval = 0
    private(set) var dragProgress: Double = 0
    private(set) var isDragging = false
    private(set) var isHolding = false
    private(set) var pendingRoll: DeckRoll?

    /// Runs the animated `dragProgress` ramp for a programmatic deck change,
    /// finishing with `completeRoll()`. Installed by the view; when nil
    /// (headless, tests) rolls complete instantly.
    @ObservationIgnored var deckRollAnimator: ((DeckRoll) -> Void)?

    init(decks: [Deck] = Deck.sample) {
        precondition(!decks.isEmpty, "Postcards needs at least one deck")
        self.decks = decks
    }

    // MARK: - Derived state

    var currentDeck: Deck { decks[deckIndex] }
    var currentCard: Card { currentDeck.cards[cardIndex] }

    /// Chrome (progress bar, caption) is hidden while the user long-presses.
    var isChromeVisible: Bool { !isHolding }

    /// The timer runs only when the user is neither holding nor dragging and
    /// no programmatic roll is turning the cube.
    var isTimerRunning: Bool { !isHolding && !isDragging && !isRolling }

    /// Whether a programmatic deck roll is animating.
    var isRolling: Bool { pendingRoll != nil }

    /// Fill fraction of the current card's progress segment.
    var cardProgress: Double { min(cardElapsed / Self.cardDuration, 1) }

    var canGoToNextDeck: Bool { deckIndex < decks.count - 1 }
    var canGoToPreviousDeck: Bool { deckIndex > 0 }

    /// Which card a given deck shows: the live one for the current deck, the
    /// destination card (its last) while a backward roll turns the previous
    /// deck in, the first card for any other neighbour.
    func cardIndex(forDeckAt index: Int) -> Int {
        if index == deckIndex { return cardIndex }
        if pendingRoll == .backward, index == deckIndex - 1 {
            return decks[index].lastCardIndex
        }
        return 0
    }

    // MARK: - Card navigation

    /// Next card, rolling over into the next deck's first card through the
    /// cube turn. Clamps on the very last card of the very last deck.
    func advanceCard() {
        guard !isRolling else { return }
        if cardIndex < currentDeck.lastCardIndex {
            cardIndex += 1
            resetTimer()
        } else if canGoToNextDeck {
            beginRoll(.forward)
        } else {
            resetTimer()
        }
    }

    /// Previous card, rolling back into the previous deck's *last* card
    /// through the cube turn. Clamps on the very first card of the very
    /// first deck.
    func retreatCard() {
        guard !isRolling else { return }
        if cardIndex > 0 {
            cardIndex -= 1
            resetTimer()
        } else if canGoToPreviousDeck {
            beginRoll(.backward)
        } else {
            resetTimer()
        }
    }

    private func beginRoll(_ roll: DeckRoll) {
        pendingRoll = roll
        if let deckRollAnimator {
            deckRollAnimator(roll)
        } else {
            completeRoll()
        }
    }

    /// Applies a finished programmatic roll. The ramp has brought
    /// `dragProgress` to ±1, so switching decks and zeroing it is visually a
    /// no-op.
    func completeRoll() {
        switch pendingRoll {
        case .forward where canGoToNextDeck:
            deckIndex += 1
            cardIndex = 0
        case .backward where canGoToPreviousDeck:
            deckIndex -= 1
            cardIndex = currentDeck.lastCardIndex
        default:
            break
        }
        pendingRoll = nil
        dragProgress = 0
        resetTimer()
    }

    /// Right third advances, left third retreats, middle third is inert.
    func handleTap(at location: CGPoint, width: Double) {
        guard width > 0 else { return }
        if location.x >= width * 2 / 3 {
            advanceCard()
        } else if location.x <= width / 3 {
            retreatCard()
        }
    }

    // MARK: - Timer

    /// Feeds the auto-advance timer. Ignored while paused.
    func tick(_ delta: TimeInterval) {
        guard isTimerRunning, delta > 0 else { return }
        cardElapsed += delta
        if cardElapsed >= Self.cardDuration {
            advanceCard()
        }
    }

    /// Long-press pauses the timer and hides the chrome.
    func setHolding(_ holding: Bool) {
        isHolding = holding
    }

    private func resetTimer() {
        cardElapsed = 0
    }

    // MARK: - Deck drag

    func beginDrag() {
        isDragging = true
    }

    /// Live drag update. `translation` is the horizontal drag translation in
    /// points (negative = dragging towards the next deck).
    func updateDrag(translation: Double, width: Double) {
        guard width > 0, !isRolling else { return }
        isDragging = true
        dragProgress = resisted(rawProgress(translation: translation, width: width))
    }

    /// Decides what a released drag should do, taking the release velocity
    /// (points per second) into account.
    func resolveDrag(translation: Double, width: Double, velocity: Double) -> DragOutcome {
        guard width > 0 else { return .snapBack }
        let progress = resisted(rawProgress(translation: translation, width: width))
        let projected = progress - (velocity * Self.velocityProjection) / width
        if projected >= Self.commitThreshold, canGoToNextDeck { return .next }
        if projected <= -Self.commitThreshold, canGoToPreviousDeck { return .previous }
        return .snapBack
    }

    /// Where `dragProgress` should be animated to before the outcome is applied.
    func settleProgress(for outcome: DragOutcome) -> Double {
        switch outcome {
        case .snapBack: 0
        case .next: 1
        case .previous: -1
        }
    }

    /// How long the settle animation for a resolved drag should take
    /// (spec §3): a committed turn finishes the remaining rotation in
    /// `0.2 s × remaining progress` (min 0.08 s), a snap-back eases home
    /// in 0.3 s.
    func settleDuration(for outcome: DragOutcome) -> TimeInterval {
        switch outcome {
        case .snapBack:
            Self.snapBackDuration
        case .next, .previous:
            max(
                Self.completionUnitDuration * abs(settleProgress(for: outcome) - dragProgress),
                Self.completionMinimumDuration
            )
        }
    }

    /// Drives `dragProgress` during the settle and roll animations.
    func setDragProgress(_ progress: Double) {
        dragProgress = min(max(progress, -1), 1)
    }

    /// Applies a resolved drag once the settle animation has finished. At that
    /// point the target deck already fills the screen, so re-centring the strip
    /// on it and zeroing `dragProgress` is visually a no-op.
    func completeDrag(_ outcome: DragOutcome) {
        switch outcome {
        case .next where canGoToNextDeck:
            deckIndex += 1
            cardIndex = 0
            resetTimer()
        case .previous where canGoToPreviousDeck:
            deckIndex -= 1
            cardIndex = 0
            resetTimer()
        default:
            break
        }
        dragProgress = 0
        isDragging = false
    }

    // MARK: - Debug scrub hook

    #if DEBUG
    /// Poses the viewer on a transition frame, exactly where a live drag held
    /// at `progress` screen widths would leave it: the drag is still in flight
    /// (so the timer stays frozen) and the chrome rests visible. Only the
    /// existing navigation state is written — no separate rendering path.
    ///
    /// Rubber-banding applies as it does for a real drag, so posing past the
    /// first or last deck reproduces the damped frame rather than an
    /// impossible one. See `docs/cube-transition-spec.md` §6.
    func applyScrub(deckIndex index: Int, progress: Double) {
        deckIndex = min(max(index, 0), decks.count - 1)
        cardIndex = 0
        isHolding = false
        isDragging = true
        dragProgress = resisted(progress)
        resetTimer()
    }
    #endif

    private func rawProgress(translation: Double, width: Double) -> Double {
        -translation / width
    }

    /// Clamps to [-1, 1] and rubber-bands past the first and last deck.
    private func resisted(_ raw: Double) -> Double {
        let blocked = (raw > 0 && !canGoToNextDeck) || (raw < 0 && !canGoToPreviousDeck)
        let value = blocked ? raw * Self.rubberBandFactor : raw
        return min(max(value, -1), 1)
    }
}
