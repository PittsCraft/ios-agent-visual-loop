import Testing
@testable import Postcards

/// Covers the debug scrub hook the verification harness drives the app with
/// (`docs/cube-transition-spec.md` §6): argument parsing and the posed state.
@MainActor
struct ScrubHookTests {

    private func makeModel() -> StoriesViewModel {
        StoriesViewModel(decks: [
            Deck(id: 0, title: "A", caption: "a", hue: 0.1, cardCount: 3),
            Deck(id: 1, title: "B", caption: "b", hue: 0.4, cardCount: 4),
            Deck(id: 2, title: "C", caption: "c", hue: 0.7, cardCount: 3)
        ])
    }

    // MARK: - Argument parsing

    @Test func parsesTheFlagAnywhereInTheArgumentList() {
        let scrub = ScrubArguments(arguments: ["/path/App", "-x", "1", "--scrub", "2", "-0.5"])
        #expect(scrub == ScrubArguments(arguments: ["--scrub", "2", "-0.5"]))
        #expect(scrub?.deckIndex == 2)
        #expect(scrub?.progress == -0.5)
    }

    @Test func rejectsAbsentIncompleteOrOutOfRangeArguments() {
        #expect(ScrubArguments(arguments: ["/path/App"]) == nil)
        #expect(ScrubArguments(arguments: ["--scrub"]) == nil)
        #expect(ScrubArguments(arguments: ["--scrub", "1"]) == nil)
        #expect(ScrubArguments(arguments: ["--scrub", "one", "0.5"]) == nil)
        #expect(ScrubArguments(arguments: ["--scrub", "1", "half"]) == nil)
        #expect(ScrubArguments(arguments: ["--scrub", "-1", "0.5"]) == nil)
        #expect(ScrubArguments(arguments: ["--scrub", "1", "1.5"]) == nil)
        #expect(ScrubArguments(arguments: ["--scrub", "1", "nan"]) == nil)
    }

    // MARK: - Posed state

    @Test func posesTheTransitionFrameWithTheTimerFrozen() {
        let model = makeModel()
        model.applyScrub(deckIndex: 1, progress: 0.25)

        #expect(model.deckIndex == 1)
        #expect(model.cardIndex == 0)
        #expect(abs(model.dragProgress - 0.25) < 0.0001)
        #expect(model.isTimerRunning == false)
        #expect(model.isChromeVisible)

        model.tick(3)
        #expect(model.cardProgress == 0)
    }

    @Test func posedStateMatchesTheEquivalentHeldDrag() {
        let width = 400.0
        for progress in [-1.0, -0.5, 0, 0.25, 0.5, 0.75, 1.0] {
            let dragged = makeModel()
            while dragged.deckIndex < 1 { dragged.completeDrag(.next) }
            dragged.beginDrag()
            dragged.updateDrag(translation: -progress * width, width: width)

            let scrubbed = makeModel()
            scrubbed.applyScrub(deckIndex: 1, progress: progress)

            #expect(abs(scrubbed.dragProgress - dragged.dragProgress) < 0.0001)
            #expect(scrubbed.isDragging == dragged.isDragging)
            #expect(scrubbed.isRubberBanding == dragged.isRubberBanding)
        }
    }

    @Test func posingRubberBandsAndClampsLikeARealDrag() {
        let first = makeModel()
        first.applyScrub(deckIndex: 0, progress: -0.5)
        #expect(first.dragProgress < 0)
        #expect(first.dragProgress > -0.5)
        #expect(first.isRubberBanding)

        let last = makeModel()
        last.applyScrub(deckIndex: 2, progress: 1)
        #expect(last.dragProgress > 0)
        #expect(last.dragProgress < StoriesViewModel.commitThreshold)
        #expect(last.isRubberBanding)

        let beyond = makeModel()
        beyond.applyScrub(deckIndex: 99, progress: 0.5)
        #expect(beyond.deckIndex == 2)
    }

    @Test func resetsTheCardAndTheElapsedTime() {
        let model = makeModel()
        model.advanceCard()
        model.tick(2)
        model.applyScrub(deckIndex: 0, progress: 0.5)

        #expect(model.cardIndex == 0)
        #expect(model.cardProgress == 0)
    }
}
