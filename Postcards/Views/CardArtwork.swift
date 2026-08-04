import SwiftUI

/// The "image" of a card: layered gradients plus a large index label.
/// Everything is drawn at runtime — the app ships no image assets.
struct CardArtwork: View {
    let deck: Deck
    let card: Card

    var body: some View {
        ZStack {
            // Base wash, tilted a little differently on every card.
            LinearGradient(
                colors: [deepShade, midShade, accentShade],
                startPoint: baseStart,
                endPoint: baseEnd
            )

            // Soft bloom that walks down the deck card after card.
            RadialGradient(
                colors: [accentShade.opacity(0.9), accentShade.opacity(0.15), .clear],
                center: bloomCenter,
                startRadius: 0,
                endRadius: 380
            )
            .blendMode(.plusLighter)

            // Counter-diagonal sheen.
            LinearGradient(
                colors: [.white.opacity(0.16), .clear, .clear],
                startPoint: .bottomLeading,
                endPoint: .topTrailing
            )
            .blendMode(.softLight)

            // Vignette, so the chrome and the label stay readable.
            LinearGradient(
                colors: [.black.opacity(0.5), .clear, .black.opacity(0.55)],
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
            .shadow(color: .black.opacity(0.3), radius: 26, y: 12)
    }

    // MARK: - Palette

    /// How far through its deck this card sits, in [0, 1].
    private var ratio: Double {
        Double(card.position - 1) / Double(max(card.total - 1, 1))
    }

    private var deepShade: Color {
        Color(hue: hue(offset: 0), saturation: 0.78, brightness: 0.16)
    }

    private var midShade: Color {
        Color(hue: hue(offset: 0.03), saturation: 0.66, brightness: 0.40)
    }

    private var accentShade: Color {
        Color(hue: hue(offset: 0.07), saturation: 0.52, brightness: 0.86)
    }

    /// Cards walk a little further along the hue wheel as the deck progresses,
    /// so they read as a family without repeating.
    private func hue(offset: Double) -> Double {
        (deck.hue + offset + 0.06 * ratio).truncatingRemainder(dividingBy: 1)
    }

    // MARK: - Geometry

    private var baseStart: UnitPoint {
        card.position.isMultiple(of: 2) ? .topTrailing : .topLeading
    }

    private var baseEnd: UnitPoint {
        card.position.isMultiple(of: 2) ? .bottomLeading : .bottomTrailing
    }

    private var bloomCenter: UnitPoint {
        UnitPoint(x: 0.24 + 0.52 * ratio, y: 0.7 - 0.42 * ratio)
    }
}
