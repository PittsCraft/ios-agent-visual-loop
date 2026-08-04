import SwiftUI

/// The viewer. Lays the decks out as faces of the transition cube
/// (`docs/cube-transition-spec.md` §2) posed from `model.dragProgress`, so the
/// deck-to-deck transition is a 3D cube turn driven by an explicit progress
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
        .onChange(of: model.programmaticTurnCount) { _, token in
            // A deck rollover posed `dragProgress` on the far side of the
            // turn (a frame pixel-identical to the one before it); ramp it
            // back to rest through the same cube geometry as a drag (§3).
            withAnimation(.easeInOut(duration: StoriesViewModel.programmaticTurnDuration)) {
                model.setDragProgress(0)
            } completion: {
                model.finishProgrammaticTurn(token)
            }
        }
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
                    cardProgress: model.cardProgress(forDeckAt: index),
                    chromeVisible: model.isChromeVisible,
                    topInset: topInset
                )
                .frame(width: size.width, height: size.height)
                .modifier(CubeFaceEffect(
                    offset: offset,
                    dragProgress: model.dragProgress,
                    blockedForward: !model.canGoToNextDeck,
                    blockedBackward: !model.canGoToPreviousDeck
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
                // §3: monotone, no overshoot — a cube does not bounce.
                withAnimation(.easeOut(duration: model.settleDuration(for: outcome))) {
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
