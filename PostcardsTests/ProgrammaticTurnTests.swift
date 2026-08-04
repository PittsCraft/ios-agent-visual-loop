import Testing
@testable import Postcards

/// Covers the programmatic cube turn: auto-advance or a tap rolling over a
/// deck boundary updates the logical state synchronously and leaves a turn
/// behind for the view to animate (spec §3).
@MainActor
struct ProgrammaticTurnTests {

    private let width = 400.0

    private func makeModel() -> StoriesViewModel {
        StoriesViewModel(decks: [
            Deck(id: 0, title: "A", caption: "a", hue: 0.1, cardCount: 3),
            Deck(id: 1, title: "B", caption: "b", hue: 0.4, cardCount: 4),
            Deck(id: 2, title: "C", caption: "c", hue: 0.7, cardCount: 3)
        ])
    }

    /// A model resting on the last card of the first deck, mid-timer.
    private func makeModelOnLastCard() -> StoriesViewModel {
        let model = makeModel()
        model.advanceCard()
        model.advanceCard()
        model.tick(2)
        return model
    }

    @Test func rollingForwardStartsATurnAndMovesTheDeckSynchronously() throws {
        let model = makeModelOnLastCard()
        let frozenProgress = model.cardProgress
        model.advanceCard()

        #expect(model.deckIndex == 1)
        #expect(model.cardIndex == 0)
        #expect(model.cardProgress == 0)

        let turn = try #require(model.programmaticTurn)
        #expect(turn.fromDeck == 0)
        #expect(turn.fromCard == 2)
        #expect(turn.fromCardProgress == frozenProgress)
        #expect(turn.direction == .forward)
        #expect(turn.progress == 0)
    }

    @Test func rollingBackwardStartsABackwardTurn() throws {
        let model = makeModel()
        model.completeDrag(.next)
        model.retreatCard()

        #expect(model.deckIndex == 0)
        #expect(model.cardIndex == 2)

        let turn = try #require(model.programmaticTurn)
        #expect(turn.fromDeck == 1)
        #expect(turn.fromCard == 0)
        #expect(turn.direction == .backward)
    }

    @Test func timerRolloverCapturesAFullProgressBar() {
        let model = makeModel()
        model.advanceCard()
        model.advanceCard()
        model.tick(StoriesViewModel.cardDuration)

        #expect(model.deckIndex == 1)
        #expect(model.programmaticTurn?.fromCardProgress == 1)
    }

    @Test func cardChangesInsideADeckStayHardCuts() {
        let model = makeModel()
        model.advanceCard()
        #expect(model.programmaticTurn == nil)
    }

    @Test func clampedEndsCreateNoTurn() {
        let first = makeModel()
        first.retreatCard()
        #expect(first.programmaticTurn == nil)

        let last = makeModel()
        last.completeDrag(.next)
        last.completeDrag(.next)
        last.advanceCard()
        last.advanceCard()
        last.advanceCard()
        #expect(last.deckIndex == 2)
        #expect(last.cardIndex == 2)
        #expect(last.programmaticTurn == nil)
    }

    @Test func turnPosesTheStripFromTheOutgoingDeck() {
        let model = makeModelOnLastCard()
        let frozenProgress = model.cardProgress
        model.advanceCard()

        #expect(model.transitionBaseIndex == 0)
        #expect(model.transitionProgress == 0)
        #expect(model.cardIndex(forDeckAt: 0) == 2)
        #expect(model.cardProgress(forDeckAt: 0) == frozenProgress)
        #expect(model.cardIndex(forDeckAt: 1) == 0)
        #expect(model.cardProgress(forDeckAt: 1) == 0)

        model.setTurnProgress(0.5)
        #expect(model.transitionProgress == 0.5)
    }

    @Test func backwardTurnProgressIsNegative() {
        let model = makeModel()
        model.completeDrag(.next)
        model.retreatCard()
        model.setTurnProgress(0.25)
        #expect(model.transitionBaseIndex == 1)
        #expect(model.transitionProgress == -0.25)
    }

    @Test func turnProgressClampsToTheUnitInterval() {
        let model = makeModelOnLastCard()
        model.advanceCard()
        model.setTurnProgress(1.5)
        #expect(model.programmaticTurn?.progress == 1)
        model.setTurnProgress(-0.5)
        #expect(model.programmaticTurn?.progress == 0)
    }

    @Test func finishingATurnRestoresTheRestingStrip() {
        let model = makeModelOnLastCard()
        model.advanceCard()
        let turnID = model.programmaticTurn?.id ?? 0

        model.finishTurn(id: turnID - 1)
        #expect(model.programmaticTurn != nil)

        model.finishTurn(id: turnID)
        #expect(model.programmaticTurn == nil)
        #expect(model.transitionBaseIndex == 1)
        #expect(model.transitionProgress == 0)
    }

    @Test func aNewDragTakesOverFromTheTurn() {
        let model = makeModelOnLastCard()
        model.advanceCard()
        model.updateDrag(translation: -width / 4, width: width)

        #expect(model.programmaticTurn == nil)
        #expect(model.transitionBaseIndex == 1)
        #expect(abs(model.transitionProgress - 0.25) < 0.0001)
    }

    @Test func scrubbingCancelsTheTurn() {
        let model = makeModelOnLastCard()
        model.advanceCard()
        model.applyScrub(deckIndex: 0, progress: 0.5)

        #expect(model.programmaticTurn == nil)
        #expect(model.transitionBaseIndex == 0)
        #expect(abs(model.transitionProgress - 0.5) < 0.0001)
    }

    @Test func timerKeepsRunningThroughATurn() {
        let model = makeModelOnLastCard()
        model.advanceCard()
        #expect(model.isTimerRunning)
    }
}
