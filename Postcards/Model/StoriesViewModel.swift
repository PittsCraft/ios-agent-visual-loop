import CoreGraphics
import Foundation
import Observation

/// Which way a programmatic deck change turns the cube.
enum DeckTurnDirection {
    case forward
    case backward
}

/// Owns every piece of navigation state for the viewer: which deck is on
/// screen, which card inside it, how far the auto-advance timer has run, and
/// how far the deck-to-deck drag has travelled.
///
/// `dragProgress` is deliberately first-class observable state in [-1, 1]:
/// `0` is "deck `deckIndex` fills the screen", `+1` is "the next deck fills
/// the screen", `-1` is "the previous deck fills the screen". Views read it to
/// pose the cube faces; nothing about the transition is hidden inside a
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

    /// A programmatic deck change (auto-advance or a tap rolling over a deck
    /// boundary) rendered as the same cube turn a drag produces. The logical
    /// state moves synchronously; the turn only carries what the strip needs
    /// to keep drawing the outgoing face while the view animates `progress`
    /// from 0 to 1 (spec §3: a 0.3 s ease-in-out ramp).
    struct ProgrammaticTurn: Equatable, Identifiable {
        let id: Int
        /// The deck the turn rotates away from — the transition's base.
        let fromDeck: Int
        /// The card the outgoing face keeps showing, frozen mid-turn.
        let fromCard: Int
        /// The outgoing card's progress-bar fill, frozen mid-turn.
        let fromCardProgress: Double
        let direction: DeckTurnDirection
        /// Visual progress of the turn in [0, 1], animated by the view.
        var progress: Double = 0
    }

    /// Seconds a card stays on screen before auto-advancing.
    static let cardDuration: TimeInterval = 5
    /// Fraction of the screen a drag must cover (after velocity projection) to commit.
    static let commitThreshold: Double = 0.5
    /// How far ahead the release velocity is projected, in seconds.
    static let velocityProjection: TimeInterval = 0.2
    /// Damping applied when dragging past the first or last deck.
    static let rubberBandFactor: Double = 0.3

    let decks: [Deck]

    private(set) var deckIndex: Int = 0
    private(set) var cardIndex: Int = 0
    private(set) var cardElapsed: TimeInterval = 0
    private(set) var dragProgress: Double = 0
    private(set) var isDragging = false
    private(set) var isHolding = false
    private(set) var programmaticTurn: ProgrammaticTurn?
    private var turnCount = 0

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

    /// The deck the transition rotates away from: the current deck, or the
    /// outgoing deck while a programmatic turn is in flight.
    var transitionBaseIndex: Int {
        programmaticTurn?.fromDeck ?? deckIndex
    }

    /// Signed transition progress in [-1, 1] relative to
    /// `transitionBaseIndex` — the single value the strip is laid out from,
    /// whether it comes from a drag, the scrub hook, or a programmatic turn.
    var transitionProgress: Double {
        guard let turn = programmaticTurn else { return dragProgress }
        return turn.direction == .forward ? turn.progress : -turn.progress
    }

    /// Which card a given deck shows: the live one for the current deck,
    /// the frozen outgoing card mid-turn, the first card for neighbours
    /// rotating in.
    func cardIndex(forDeckAt index: Int) -> Int {
        if let turn = programmaticTurn, index == turn.fromDeck { return turn.fromCard }
        return index == deckIndex ? cardIndex : 0
    }

    /// The progress-bar fill a given deck's face shows: frozen for the
    /// outgoing face of a programmatic turn, live otherwise.
    func cardProgress(forDeckAt index: Int) -> Double {
        if let turn = programmaticTurn, index == turn.fromDeck { return turn.fromCardProgress }
        return cardProgress
    }

    // MARK: - Card navigation

    /// Next card, rolling over into the next deck's first card as a cube
    /// turn. Clamps on the very last card of the very last deck. Card changes
    /// inside the deck stay hard cuts.
    func advanceCard() {
        if cardIndex < currentDeck.lastCardIndex {
            cardIndex += 1
        } else if canGoToNextDeck {
            beginProgrammaticTurn(.forward)
        }
        resetTimer()
    }

    /// Previous card, rolling back into the previous deck's *last* card as a
    /// cube turn. Clamps on the very first card of the very first deck.
    func retreatCard() {
        if cardIndex > 0 {
            cardIndex -= 1
        } else if canGoToPreviousDeck {
            beginProgrammaticTurn(.backward)
        }
        resetTimer()
    }

    /// Rolls the deck over immediately and leaves a turn behind for the view
    /// to animate: the outgoing face keeps this frame's card and bar fill, so
    /// the ramp starts pixel-identical to what was on screen.
    private func beginProgrammaticTurn(_ direction: DeckTurnDirection) {
        turnCount += 1
        programmaticTurn = ProgrammaticTurn(
            id: turnCount,
            fromDeck: deckIndex,
            fromCard: cardIndex,
            fromCardProgress: cardProgress,
            direction: direction
        )
        switch direction {
        case .forward:
            deckIndex += 1
            cardIndex = 0
        case .backward:
            deckIndex -= 1
            cardIndex = currentDeck.lastCardIndex
        }
    }

    /// Drives the visual turn; called by the view inside its animation.
    func setTurnProgress(_ progress: Double) {
        programmaticTurn?.progress = min(max(progress, 0), 1)
    }

    /// Clears a finished turn. The id guards against a newer turn having
    /// replaced the one this completion belongs to.
    func finishTurn(id: Int) {
        guard programmaticTurn?.id == id else { return }
        programmaticTurn = nil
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
        programmaticTurn = nil
    }

    /// Live drag update. `translation` is the horizontal drag translation in
    /// points (negative = dragging towards the next deck). The finger takes
    /// over from any programmatic turn still in flight.
    func updateDrag(translation: Double, width: Double) {
        guard width > 0 else { return }
        isDragging = true
        programmaticTurn = nil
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
        programmaticTurn = nil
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
