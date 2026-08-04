import SwiftUI

/// The viewer. Renders the decks as faces of the deck-to-deck cube turn
/// (docs/cube-transition-spec.md), every face positioned from
/// `model.dragProgress`, so the transition is driven by an explicit progress
/// value rather than by a paging container.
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
        .onAppear {
            model.deckRollAnimator = { [weak model] roll in
                guard let model else { return }
                withAnimation(.easeInOut(duration: StoriesViewModel.rollDuration)) {
                    model.setDragProgress(roll == .forward ? 1 : -1)
                } completion: {
                    model.completeRoll()
                }
            }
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
            let slot = index - model.deckIndex
            if let face = face(forSlot: slot), abs(Double(slot) - model.dragProgress) < 1.001 {
                DeckView(
                    deck: deck,
                    cardIndex: model.cardIndex(forDeckAt: index),
                    cardProgress: model.cardProgress,
                    chromeVisible: model.isChromeVisible,
                    topInset: topInset
                )
                .frame(width: size.width, height: size.height)
                .modifier(CubeFaceModifier(
                    progress: model.dragProgress,
                    face: face,
                    hasNextDeck: model.canGoToNextDeck,
                    hasPreviousDeck: model.canGoToPreviousDeck,
                    size: size
                ))
            }
        }
    }

    /// Which cube face the deck at a strip slot plays; decks further out are
    /// never part of a single turn.
    private func face(forSlot slot: Int) -> CubeGeometry.Face? {
        switch slot {
        case 0: .current
        case 1: .next
        case -1: .previous
        default: nil
        }
    }

    // MARK: - Deck drag

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                model.updateDrag(translation: value.translation.width, width: width)
            }
            .onEnded { value in
                guard !model.isRolling else { return }
                let outcome = model.resolveDrag(
                    translation: value.translation.width,
                    width: width,
                    velocity: value.velocity.width
                )
                let settled = model.settleProgress(for: outcome)
                let duration = model.settleDuration(for: outcome)
                // Monotone ease-out: a cube does not bounce (spec §3).
                withAnimation(.easeOut(duration: duration)) {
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
