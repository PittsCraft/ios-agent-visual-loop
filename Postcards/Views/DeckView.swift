import SwiftUI

/// A single deck filling the screen: the current card's artwork plus the
/// chrome (progress bar and caption) laid over it.
struct DeckView: View {
    let deck: Deck
    let cardIndex: Int
    let cardProgress: Double
    let chromeVisible: Bool
    /// Top safe-area inset, passed down because the strip ignores safe areas.
    let topInset: CGFloat

    var body: some View {
        ZStack {
            CardArtwork(deck: deck, card: deck.cards[cardIndex])
            chrome
        }
    }

    private var chrome: some View {
        VStack(alignment: .leading, spacing: 0) {
            SegmentedProgressBar(
                count: deck.cards.count,
                currentIndex: cardIndex,
                progress: cardProgress
            )
            .padding(.horizontal, 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(deck.title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text(deck.caption)
                    .font(.system(size: 13, weight: .regular, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            Spacer(minLength: 0)
        }
        .padding(.top, topInset + 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(chromeVisible ? 1 : 0)
        .animation(.easeOut(duration: 0.22), value: chromeVisible)
        .allowsHitTesting(false)
    }
}
