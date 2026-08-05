import CoreGraphics
import Testing
@testable import Postcards

@MainActor
struct StoriesViewModelTests {

    private let width = 400.0

    private func makeModel() -> StoriesViewModel {
        StoriesViewModel(decks: [
            Deck(id: 0, title: "A", caption: "a", hue: 0.1, cardCount: 3),
            Deck(id: 1, title: "B", caption: "b", hue: 0.4, cardCount: 4),
            Deck(id: 2, title: "C", caption: "c", hue: 0.7, cardCount: 3)
        ])
    }

    /// Puts the model on a given deck/card without going through the gestures.
    private func makeModel(deck: Int, card: Int) -> StoriesViewModel {
        let model = makeModel()
        while model.deckIndex < deck { model.completeDrag(.next) }
        while model.cardIndex < card { model.advanceCard() }
        return model
    }

    // MARK: - Cards

    @Test func startsOnFirstCardOfFirstDeck() {
        let model = makeModel()
        #expect(model.deckIndex == 0)
        #expect(model.cardIndex == 0)
        #expect(model.cardProgress == 0)
    }

    @Test func advancingRollsThroughCardsThenIntoTheNextDeck() {
        let model = makeModel()
        model.advanceCard()
        #expect(model.deckIndex == 0)
        #expect(model.cardIndex == 1)

        model.advanceCard()
        model.advanceCard()
        #expect(model.deckIndex == 1)
        #expect(model.cardIndex == 0)
    }

    @Test func retreatingRollsBackIntoThePreviousDeckLastCard() {
        let model = makeModel(deck: 1, card: 2)
        model.retreatCard()
        #expect(model.cardIndex == 1)

        model.retreatCard()
        model.retreatCard()
        #expect(model.deckIndex == 0)
        #expect(model.cardIndex == 2)
    }

    @Test func clampsAtBothEndsOfTheContent() {
        let start = makeModel()
        start.retreatCard()
        #expect(start.deckIndex == 0)
        #expect(start.cardIndex == 0)

        let end = makeModel(deck: 2, card: 2)
        end.advanceCard()
        #expect(end.deckIndex == 2)
        #expect(end.cardIndex == 2)
    }

    @Test func tapZonesAdvanceRetreatAndIgnoreTheMiddle() {
        let model = makeModel()
        model.handleTap(at: CGPoint(x: width * 0.9, y: 300), width: width)
        #expect(model.cardIndex == 1)

        model.handleTap(at: CGPoint(x: width * 0.5, y: 300), width: width)
        #expect(model.cardIndex == 1)

        model.handleTap(at: CGPoint(x: width * 0.1, y: 300), width: width)
        #expect(model.cardIndex == 0)
    }

    // MARK: - Timer

    @Test func timerAutoAdvancesAfterCardDuration() {
        let model = makeModel()
        model.tick(StoriesViewModel.cardDuration - 0.1)
        #expect(model.cardIndex == 0)
        #expect(model.cardProgress > 0.9)

        model.tick(0.1)
        #expect(model.cardIndex == 1)
        #expect(model.cardProgress == 0)
    }

    @Test func longPressPausesTheTimerAndHidesTheChrome() {
        let model = makeModel()
        model.setHolding(true)
        #expect(model.isChromeVisible == false)

        model.tick(3)
        #expect(model.cardProgress == 0)

        model.setHolding(false)
        model.tick(3)
        #expect(model.cardProgress > 0)
        #expect(model.isChromeVisible)
    }

    @Test func draggingPausesTheTimer() {
        let model = makeModel()
        model.updateDrag(translation: -40, width: width)
        #expect(model.isTimerRunning == false)

        model.tick(3)
        #expect(model.cardProgress == 0)
    }

    // MARK: - Deck drag

    @Test func dragProgressTracksTranslationAndRubberBandsPastTheEdges() {
        let model = makeModel(deck: 1, card: 0)
        model.updateDrag(translation: -width / 4, width: width)
        #expect(abs(model.dragProgress - 0.25) < 0.0001)
        model.updateDrag(translation: width / 4, width: width)
        #expect(abs(model.dragProgress + 0.25) < 0.0001)

        let first = makeModel()
        first.updateDrag(translation: width / 2, width: width)
        #expect(first.dragProgress < 0)
        #expect(first.dragProgress > -0.5 * StoriesViewModel.commitThreshold)

        let last = makeModel(deck: 2, card: 0)
        last.updateDrag(translation: -width, width: width)
        #expect(last.dragProgress > 0)
        #expect(last.dragProgress < StoriesViewModel.commitThreshold)
    }

    @Test func halfTheScreenIsTheSnapThreshold() {
        let model = makeModel(deck: 1, card: 0)

        let short = model.resolveDrag(translation: -width * 0.4, width: width, velocity: 0)
        #expect(short == .snapBack)
        #expect(model.settleProgress(for: short) == 0)

        let long = model.resolveDrag(translation: -width * 0.6, width: width, velocity: 0)
        #expect(long == .next)
        #expect(model.settleProgress(for: long) == 1)

        let back = model.resolveDrag(translation: width * 0.6, width: width, velocity: 0)
        #expect(back == .previous)
        #expect(model.settleProgress(for: back) == -1)
    }

    @Test func fastFlickCommitsBelowTheThreshold() {
        let model = makeModel()
        #expect(model.resolveDrag(translation: -width * 0.2, width: width, velocity: 0) == .snapBack)
        #expect(model.resolveDrag(translation: -width * 0.2, width: width, velocity: -1200) == .next)
    }

    @Test func dragsPastTheEdgesNeverCommit() {
        let first = makeModel()
        #expect(first.resolveDrag(translation: width, width: width, velocity: 3000) == .snapBack)

        let last = makeModel(deck: 2, card: 0)
        #expect(last.resolveDrag(translation: -width, width: width, velocity: -3000) == .snapBack)
    }

    @Test func completingADragMovesDeckAndResetsCardAndTimer() {
        let model = makeModel(deck: 0, card: 2)
        model.tick(2)
        model.updateDrag(translation: -width * 0.7, width: width)
        model.completeDrag(.next)

        #expect(model.deckIndex == 1)
        #expect(model.cardIndex == 0)
        #expect(model.dragProgress == 0)
        #expect(model.cardProgress == 0)
        #expect(model.isTimerRunning)
    }

    @Test func snappingBackKeepsDeckCardAndElapsedTime() {
        let model = makeModel(deck: 1, card: 2)
        model.tick(2)
        model.updateDrag(translation: -width * 0.2, width: width)
        model.completeDrag(.snapBack)

        #expect(model.deckIndex == 1)
        #expect(model.cardIndex == 2)
        #expect(model.dragProgress == 0)
        #expect(model.cardProgress > 0.3)
    }

    @Test func rubberBandStateFollowsBlockedDrags() {
        let first = makeModel()
        first.updateDrag(translation: width / 2, width: width)
        #expect(first.isRubberBanding)

        first.updateDrag(translation: -width / 4, width: width)
        #expect(first.isRubberBanding == false)

        first.updateDrag(translation: width / 2, width: width)
        first.completeDrag(.snapBack)
        #expect(first.isRubberBanding == false)

        let middle = makeModel(deck: 1, card: 0)
        middle.updateDrag(translation: -width / 2, width: width)
        #expect(middle.isRubberBanding == false)
    }

    // MARK: - Programmatic deck changes

    @Test func deckRolloverRidesTheInstalledRamp() {
        let model = makeModel(deck: 0, card: 2)
        var requested: [StoriesViewModel.DragOutcome] = []
        model.programmaticDeckChange = { requested.append($0) }

        model.advanceCard()
        #expect(requested == [.next])
        #expect(model.deckIndex == 0)
        #expect(model.cardIndex == 2)

        // What the installed ramp does once the cube has settled.
        model.beginDrag()
        model.setDragProgress(1)
        model.completeProgrammaticChange(.next)
        #expect(model.deckIndex == 1)
        #expect(model.cardIndex == 0)
        #expect(model.dragProgress == 0)
        #expect(model.isDragging == false)
        #expect(model.isTimerRunning)
    }

    @Test func withinDeckNavigationNeverInvokesTheRamp() {
        let model = makeModel(deck: 1, card: 1)
        var rampCalls = 0
        model.programmaticDeckChange = { _ in rampCalls += 1 }

        model.advanceCard()
        model.retreatCard()
        #expect(rampCalls == 0)
        #expect(model.cardIndex == 1)
    }

    @Test func programmaticRetreatLandsOnThePreviousDecksLastCard() {
        let model = makeModel(deck: 1, card: 0)
        model.completeProgrammaticChange(.previous)
        #expect(model.deckIndex == 0)
        #expect(model.cardIndex == 2)
        #expect(model.dragProgress == 0)
    }

    @Test func rolloverIsDroppedWhileASettleOwnsTheDrag() {
        let model = makeModel(deck: 0, card: 2)
        var rampCalls = 0
        model.programmaticDeckChange = { _ in rampCalls += 1 }

        model.beginDrag()
        model.advanceCard()
        #expect(rampCalls == 0)
        #expect(model.deckIndex == 0)
    }

    @Test func neighbouringDecksShowTheirFirstCard() {
        let model = makeModel(deck: 1, card: 2)
        #expect(model.cardIndex(forDeckAt: 1) == 2)
        #expect(model.cardIndex(forDeckAt: 0) == 0)
        #expect(model.cardIndex(forDeckAt: 2) == 0)
    }
}
