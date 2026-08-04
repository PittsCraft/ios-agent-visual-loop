import Foundation

/// One full-screen image card inside a deck. The artwork is drawn
/// programmatically from `position` / `total` and the owning deck's hue.
struct Card: Identifiable, Hashable {
    let id: Int
    /// 1-based position of the card inside its deck.
    let position: Int
    /// Number of cards in the owning deck.
    let total: Int

    /// Large label burned into the artwork, e.g. "2 · 3".
    var label: String { "\(position) · \(total)" }
}

/// A story: an ordered run of 3–5 cards sharing a hue and a caption.
struct Deck: Identifiable, Hashable {
    let id: Int
    let title: String
    let caption: String
    /// Base hue in [0, 1], used by the generated artwork.
    let hue: Double
    let cards: [Card]

    init(id: Int, title: String, caption: String, hue: Double, cardCount: Int) {
        self.id = id
        self.title = title
        self.caption = caption
        self.hue = hue
        self.cards = (1...cardCount).map { position in
            Card(id: id * 100 + position, position: position, total: cardCount)
        }
    }

    var lastCardIndex: Int { cards.count - 1 }
}

extension Deck {
    /// The five decks the app ships with.
    static let sample: [Deck] = [
        Deck(id: 0, title: "Harbour Light", caption: "Cap Fréhel · low tide", hue: 0.56, cardCount: 4),
        Deck(id: 1, title: "Dune Drift", caption: "Sable d'Or · first light", hue: 0.07, cardCount: 3),
        Deck(id: 2, title: "Pine Corridor", caption: "Brocéliande · after rain", hue: 0.37, cardCount: 5),
        Deck(id: 3, title: "Night Ferry", caption: "Crossing at 23:40", hue: 0.71, cardCount: 4),
        Deck(id: 4, title: "Salt Flats", caption: "Guérande · August", hue: 0.93, cardCount: 3)
    ]
}
