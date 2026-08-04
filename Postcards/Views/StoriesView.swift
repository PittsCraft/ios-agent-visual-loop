import SwiftUI

/// The viewer. Lays the decks out as faces of the spec's 3D cube and poses
/// them from `model.transitionProgress`, so the deck-to-deck transition is a
/// cube turn driven by an explicit progress value rather than by a paging
/// container. Live drags, the debug scrub hook and programmatic turns all
/// flow through the same layout code here.
struct StoriesView: View {
    @State private var model = makeLaunchModel()
    @State private var ticker = Timer.publish(every: Self.tickInterval, on: .main, in: .common).autoconnect()

    private static let tickInterval: TimeInterval = 1.0 / 30.0
    /// Programmatic deck change: 0.3 s ease-in-out ramp of progress (spec §3).
    private static let turnDuration: TimeInterval = 0.3
    /// Snap-back eases out in ≈ 0.3 s, no overshoot (spec §3).
    private static let snapBackDuration: TimeInterval = 0.3
    /// Completion animates the remaining rotation in 0.2 s × remaining
    /// progress, but never faster than 0.08 s (spec §3).
    private static let completionUnitDuration: TimeInterval = 0.2
    private static let completionMinimumDuration: TimeInterval = 0.08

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
        .onChange(of: model.programmaticTurn?.id) { _, turnID in
            guard let turnID else { return }
            withAnimation(.easeInOut(duration: Self.turnDuration)) {
                model.setTurnProgress(1)
            } completion: {
                model.finishTurn(id: turnID)
            }
        }
    }

    // MARK: - Layout

    /// The three decks around the transition's base, each a cube face posed
    /// by `CubeFaceEffect` from the one signed progress value. Faces the turn
    /// cannot show (wrong side, back-facing, resting neighbours) are parked
    /// offscreen by the effect itself, so the hierarchy stays stable across
    /// animations.
    @ViewBuilder
    private func strip(size: CGSize, topInset: CGFloat) -> some View {
        let baseIndex = model.transitionBaseIndex
        ForEach(Array(model.decks.enumerated()), id: \.element.id) { index, deck in
            if abs(index - baseIndex) <= 1 {
                DeckView(
                    deck: deck,
                    cardIndex: model.cardIndex(forDeckAt: index),
                    cardProgress: model.cardProgress(forDeckAt: index),
                    chromeVisible: model.isChromeVisible,
                    topInset: topInset
                )
                .frame(width: size.width, height: size.height)
                .modifier(CubeFaceEffect(
                    slot: CubeGeometry.Slot(offset: index - baseIndex),
                    progress: model.transitionProgress,
                    hasNextDeck: baseIndex < model.decks.count - 1,
                    hasPreviousDeck: baseIndex > 0
                ))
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
                withAnimation(releaseAnimation(outcome: outcome, settled: settled)) {
                    model.setDragProgress(settled)
                } completion: {
                    model.completeDrag(outcome)
                }
            }
    }

    /// Release dynamics per spec §3: monotone, no overshoot — a cube does
    /// not bounce.
    private func releaseAnimation(outcome: StoriesViewModel.DragOutcome, settled: Double) -> Animation {
        switch outcome {
        case .snapBack:
            return .easeOut(duration: Self.snapBackDuration)
        case .next, .previous:
            let remaining = abs(settled - model.dragProgress)
            let duration = max(Self.completionMinimumDuration, Self.completionUnitDuration * remaining)
            return .easeOut(duration: duration)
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
