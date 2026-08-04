import SwiftUI

/// The "image" of a card: layered gradients plus a large index label.
/// Everything is drawn at runtime — the app ships no image assets.
struct CardArtwork: View {
    let deck: Deck
    let card: Card

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [deepShade, midShade, accentShade],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [accentShade.opacity(0.85), .clear],
                center: bloomCenter,
                startRadius: 0,
                endRadius: 460
            )
            .blendMode(.plusLighter)

            AngularGradient(
                colors: [.white.opacity(0.14), .clear, .black.opacity(0.22), .clear, .white.opacity(0.14)],
                center: .init(x: 0.5, y: 0.35)
            )
            .blendMode(.overlay)

            LinearGradient(
                colors: [.black.opacity(0.45), .clear, .black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )

            indexLabel
        }
        .clipped()
    }

    private var indexLabel: some View {
        Text(card.label)
            .font(.system(size: 128, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .kerning(-4)
            .foregroundStyle(.white.opacity(0.92))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }

    // MARK: - Palette

    private var deepShade: Color {
        Color(hue: deck.hue, saturation: 0.72, brightness: 0.18)
    }

    private var midShade: Color {
        Color(hue: shifted(0.04), saturation: 0.62, brightness: 0.42)
    }

    private var accentShade: Color {
        Color(hue: shifted(0.09), saturation: 0.58, brightness: 0.78)
    }

    /// Each card in a deck leans a little further along the hue wheel, so the
    /// cards read as a family without repeating.
    private func shifted(_ amount: Double) -> Double {
        let step = amount * Double(card.position) / Double(card.total)
        return (deck.hue + step).truncatingRemainder(dividingBy: 1)
    }

    /// The radial bloom walks down the card as the deck progresses.
    private var bloomCenter: UnitPoint {
        let ratio = Double(card.position - 1) / Double(max(card.total - 1, 1))
        return UnitPoint(x: 0.25 + 0.5 * ratio, y: 0.22 + 0.45 * ratio)
    }
}
