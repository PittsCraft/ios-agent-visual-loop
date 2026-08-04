import SwiftUI

/// The viewer. Lays the decks out as faces of the 3D cube turn of
/// `docs/cube-transition-spec.md`, posed from `model.dragProgress`: the
/// transition is position-driven by an explicit progress value rather than by
/// a paging container. Past the first and last deck the strip falls back to
/// the flat, damped rubber-band slide — no cube face is invented there.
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
        ForEach(Array(model.decks.enumerated()), id: \.element.id) { index, deck in
            let offset = Double(index) - Double(model.deckIndex) - model.dragProgress
            if abs(offset) < 1.001 {
                let face = DeckView(
                    deck: deck,
                    cardIndex: model.cardIndex(forDeckAt: index),
                    cardProgress: model.cardProgress,
                    chromeVisible: model.isChromeVisible,
                    topInset: topInset
                )
                .frame(width: size.width, height: size.height)
                if model.isRubberBanding {
                    face.offset(x: offset * size.width)
                } else {
                    face.modifier(CubeFaceEffect(unitOffset: offset))
                }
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
                withAnimation(Self.settleAnimation(for: outcome, from: model.dragProgress, to: settled)) {
                    model.setDragProgress(settled)
                } completion: {
                    model.completeDrag(outcome)
                }
            }
    }

    /// Release dynamics (spec §3): completion animates the remaining rotation
    /// in 0.2 s × remaining progress (min 0.08 s); snap-back eases out in
    /// 0.3 s. Both monotone with no overshoot — a cube does not bounce.
    private static func settleAnimation(
        for outcome: StoriesViewModel.DragOutcome,
        from current: Double,
        to settled: Double
    ) -> Animation {
        switch outcome {
        case .snapBack:
            .easeOut(duration: 0.3)
        case .next, .previous:
            .easeOut(duration: max(0.2 * abs(settled - current), 0.08))
        }
    }
}

/// The model the app launches with. In DEBUG builds the harness's
/// `--scrub <deckIndex> <p>` launch argument poses it on a transition frame
/// before the first render, so nothing animates into place.
@MainActor
private func makeLaunchModel() -> StoriesViewModel {
    let model = StoriesViewModel()
    // Programmatic deck changes (auto-advance or a tap rolling over a deck
    // boundary) ride the same cube geometry: a 0.3 s ease-in-out ramp of the
    // drag progress, then the rollover applies once settled (spec §3).
    model.programmaticDeckChange = { [unowned model] outcome in
        model.beginDrag()
        withAnimation(.easeInOut(duration: 0.3)) {
            model.setDragProgress(model.settleProgress(for: outcome))
        } completion: {
            model.completeProgrammaticChange(outcome)
        }
    }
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
