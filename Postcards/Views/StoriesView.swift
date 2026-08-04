import SwiftUI

/// The viewer. Lays the decks out as a horizontal strip and positions it from
/// `model.dragProgress`, so the deck-to-deck transition is a plain slide
/// driven by an explicit progress value rather than by a paging container.
struct StoriesView: View {
    @State private var model = StoriesViewModel()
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
        ForEach(Array(model.decks.enumerated()), id: \.element.id) { index, deck in
            let offset = Double(index) - Double(model.deckIndex) - model.dragProgress
            if abs(offset) < 1.001 {
                DeckView(
                    deck: deck,
                    cardIndex: model.cardIndex(forDeckAt: index),
                    cardProgress: model.cardProgress,
                    chromeVisible: model.isChromeVisible,
                    topInset: topInset
                )
                .frame(width: size.width, height: size.height)
                .offset(x: offset * size.width)
            }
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

#Preview {
    StoriesView()
}
