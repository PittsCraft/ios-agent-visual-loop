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

    /// Seconds a card stays on screen before auto-advancing.
    static let cardDuration: TimeInterval = 5
    /// Fraction of the screen a drag must cover (after velocity projection) to commit.
    static let commitThreshold: Double = 0.5
    /// How far ahead the release velocity is projected, in seconds.
    static let velocityProjection: TimeInterval = 0.2
    /// Damping applied when dragging past the first or last deck.
    static let rubberBandFactor: Double = 0.3
    /// Seconds a committed release takes per unit of remaining rotation.
    static let commitUnitDuration: TimeInterval = 0.2
    /// Floor on the committed-release animation, however close to done.
    static let commitMinDuration: TimeInterval = 0.08
    /// Seconds a released drag takes to ease back to rest.
    static let snapBackDuration: TimeInterval = 0.3
    /// Seconds a programmatic deck change takes to turn the cube.
    static let programmaticTurnDuration: TimeInterval = 0.3

    /// The outgoing face of a programmatic deck turn: while the cube
    /// animates, the deck that was on screen keeps showing the card (and
    /// progress-bar fill) it rolled over from, instead of a neighbour's
    /// resting first card.
    struct OutgoingFace: Equatable {
        let deckIndex: Int
        let cardIndex: Int
        let cardProgress: Double
    }

    let decks: [Deck]

    private(set) var deckIndex: Int = 0
    private(set) var cardIndex: Int = 0
    private(set) var cardElapsed: TimeInterval = 0
    private(set) var dragProgress: Double = 0
    private(set) var isDragging = false
    private(set) var isHolding = false
    private(set) var outgoingFace: OutgoingFace?
    /// Counts programmatic deck turns; the view observes it to animate the
    /// posed `dragProgress` back to zero (spec §3, programmatic deck change).
    private(set) var programmaticTurnCount = 0

    init(decks: [Deck] = Deck.sample) {
        precondition(!decks.isEmpty, "Postcards needs at least one deck")
        self.decks = decks
    }

    // MARK: - Derived state

    var currentDeck: Deck { decks[deckIndex] }
    var currentCard: Card { currentDeck.cards[cardIndex] }

    /// Chrome (progress bar, caption) is hidden while the user long-presses.
    var isChromeVisible: Bool { !isHolding }

    /// The timer runs only when the user is neither holding nor dragging.
    var isTimerRunning: Bool { !isHolding && !isDragging }

    /// Fill fraction of the current card's progress segment.
    var cardProgress: Double { min(cardElapsed / Self.cardDuration, 1) }

    var canGoToNextDeck: Bool { deckIndex < decks.count - 1 }
    var canGoToPreviousDeck: Bool { deckIndex > 0 }

    /// Which card a given deck shows: the live one for the current deck,
    /// the first card for neighbours turning in — except the outgoing face
    /// of a programmatic turn, which keeps the card it rolled over from.
    func cardIndex(forDeckAt index: Int) -> Int {
        if let outgoing = outgoingFace, outgoing.deckIndex == index { return outgoing.cardIndex }
        return index == deckIndex ? cardIndex : 0
    }

    /// Progress-bar fill a given deck face shows: the frozen fill for the
    /// outgoing face of a programmatic turn, the live one otherwise.
    func cardProgress(forDeckAt index: Int) -> Double {
        if let outgoing = outgoingFace, outgoing.deckIndex == index { return outgoing.cardProgress }
        return cardProgress
    }

    // MARK: - Card navigation

    /// Next card, rolling over into the next deck's first card. Clamps on the
    /// very last card of the very last deck. Rolling over a deck boundary is
    /// a programmatic cube turn; a card change inside the deck stays a hard
    /// cut.
    func advanceCard() {
        if cardIndex < currentDeck.lastCardIndex {
            cardIndex += 1
        } else if canGoToNextDeck {
            beginProgrammaticTurn(to: deckIndex + 1)
        }
        resetTimer()
    }

    /// Previous card, rolling back into the previous deck's *last* card.
    /// Clamps on the very first card of the very first deck.
    func retreatCard() {
        if cardIndex > 0 {
            cardIndex -= 1
        } else if canGoToPreviousDeck {
            beginProgrammaticTurn(to: deckIndex - 1)
        }
        resetTimer()
    }

    /// Applies a programmatic deck change immediately, then poses
    /// `dragProgress` on the far side of the turn so the view can animate it
    /// back to zero through the exact same cube geometry as a drag (spec §3:
    /// a 0.3 s ease-in-out ramp of the transition progress). The posed frame
    /// is pixel-identical to the frame before the change.
    private func beginProgrammaticTurn(to target: Int) {
        let forward = target > deckIndex
        outgoingFace = OutgoingFace(deckIndex: deckIndex, cardIndex: cardIndex, cardProgress: cardProgress)
        deckIndex = target
        cardIndex = forward ? 0 : currentDeck.lastCardIndex
        dragProgress = forward ? -1 : 1
        programmaticTurnCount += 1
    }

    /// Ends the programmatic turn identified by `token` (the value of
    /// `programmaticTurnCount` that started it); a stale token — the turn
    /// was superseded by a newer one — is ignored.
    func finishProgrammaticTurn(_ token: Int) {
        guard token == programmaticTurnCount else { return }
        outgoingFace = nil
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
        guard width > 0 else { return }
        isDragging = true
        // A live drag supersedes any programmatic turn still in flight.
        outgoingFace = nil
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

    /// How long the settle animation runs from the current `dragProgress`
    /// (spec §3): a commit covers the remaining rotation at
    /// `commitUnitDuration` per full turn with a floor; a snap-back always
    /// eases out over `snapBackDuration`.
    func settleDuration(for outcome: DragOutcome) -> TimeInterval {
        switch outcome {
        case .snapBack:
            return Self.snapBackDuration
        case .next, .previous:
            let remaining = 1 - min(abs(dragProgress), 1)
            return max(Self.commitUnitDuration * remaining, Self.commitMinDuration)
        }
    }

    /// Drives `dragProgress` during the settle animation.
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
        outgoingFace = nil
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
        outgoingFace = nil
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
