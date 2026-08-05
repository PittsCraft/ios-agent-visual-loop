import SwiftUI

/// The viewer. Stacks the outgoing and incoming decks in the same frame and
/// swings them apart from `model.dragProgress`, so the deck-to-deck
/// transition reads as a door opening rather than as a strip sliding past.
struct StoriesView: View {
    @State private var model = makeLaunchModel()
    @State private var ticker = Timer.publish(every: Self.tickInterval, on: .main, in: .common).autoconnect()

    private static let tickInterval: TimeInterval = 1.0 / 30.0

    var body: some View {
        // Outer reader keeps the real safe-area insets (the chrome needs the
        // top one); the inner reader is the full-bleed canvas the cards fill.
        GeometryReader { safeArea in
            let topInset = safeArea.safeAreaInsets.top
            GeometryReader { geo in
                viewer(size: geo.size, topInset: topInset)
            }
            .ignoresSafeArea()
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onReceive(ticker) { _ in
            model.tick(Self.tickInterval)
        }
    }

    private func viewer(size: CGSize, topInset: CGFloat) -> some View {
        ZStack {
            Color.black
            strip(size: size, topInset: topInset)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(.rect)
        .onTapGesture { location in
            model.handleTap(at: location, width: size.width)
        }
        .onLongPressGesture(minimumDuration: 0.28, maximumDistance: 12) {
            model.setHolding(true)
        } onPressingChanged: { pressing in
            if !pressing { model.setHolding(false) }
        }
        .simultaneousGesture(dragGesture(width: size.width))
    }

    // MARK: - Layout

    @ViewBuilder
    private func strip(size: CGSize, topInset: CGFloat) -> some View {
        let progress = abs(model.dragProgress)
        if progress == 0 {
            deck(at: model.deckIndex, size: size, topInset: topInset)
        } else {
            let isForward = model.dragProgress > 0
            ZStack {
                deck(at: model.deckIndex, size: size, topInset: topInset)
                    .rotation3DEffect(
                        .degrees(isForward ? -progress * 90 : progress * 90),
                        axis: (x: 0, y: 1, z: 0),
                        anchor: isForward ? .trailing : .leading,
                        anchorZ: 0,
                        perspective: 1.0 / 3.0
                    )

                deck(at: model.deckIndex + (isForward ? 1 : -1), size: size, topInset: topInset)
                    .rotation3DEffect(
                        .degrees(isForward ? 90 * (1 - progress) : -90 * (1 - progress)),
                        axis: (x: 0, y: 1, z: 0),
                        anchor: isForward ? .leading : .trailing,
                        anchorZ: 0,
                        perspective: 1.0 / 3.0
                    )
            }
        }
    }

    /// One full-screen deck, or nothing at all past the first and last deck —
    /// the rubber-band drag has no neighbour to swing in there.
    @ViewBuilder
    private func deck(at index: Int, size: CGSize, topInset: CGFloat) -> some View {
        if model.decks.indices.contains(index) {
            DeckView(
                deck: model.decks[index],
                cardIndex: model.cardIndex(forDeckAt: index),
                cardProgress: model.cardProgress,
                chromeVisible: model.isChromeVisible,
                topInset: topInset
            )
            .frame(width: size.width, height: size.height)
        }
    }

    // MARK: - Deck drag

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                model.updateDrag(translation: value.translation.width, width: width)
            }
            .onEnded { value in
                let outcome = model.resolveDrag(
                    translation: value.translation.width,
                    width: width,
                    velocity: value.velocity.width
                )
                let settled = model.settleProgress(for: outcome)
                withAnimation(.interpolatingSpring(duration: 0.32, bounce: 0.05)) {
                    model.setDragProgress(settled)
                } completion: {
                    model.completeDrag(outcome)
                }
            }
    }
}

/// The model the app launches with. In DEBUG builds the harness's
/// `--scrub <deckIndex> <p>` launch argument poses it on a transition frame
/// before the first render, so nothing animates into place.
@MainActor
private func makeLaunchModel() -> StoriesViewModel {
    let model = StoriesViewModel()
    #if DEBUG
    if let scrub = ScrubArguments(arguments: ProcessInfo.processInfo.arguments) {
        model.applyScrub(deckIndex: scrub.deckIndex, progress: scrub.progress)
    }
    #endif
    return model
}

#Preview {
    StoriesView()
}
