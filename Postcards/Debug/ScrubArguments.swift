#if DEBUG
import Foundation

/// Debug-only launch configuration for the verification harness:
/// `--scrub <deckIndex> <p>` launches the viewer straight onto the transition
/// frame between deck `deckIndex` and its forward neighbour at drag progress
/// `p` (negative = towards the previous deck).
///
/// See `docs/cube-transition-spec.md` §6: the hook only *poses* the existing
/// view-model state, so the frame goes through the same layout code as a live
/// gesture. Parsing is deliberately strict and failure is silent — a malformed
/// or absent flag leaves a normal launch untouched.
struct ScrubArguments: Equatable {
    /// The launch-argument flag the harness passes.
    static let flag = "--scrub"

    let deckIndex: Int
    let progress: Double

    init?(arguments: [String]) {
        guard let flagIndex = arguments.firstIndex(of: Self.flag) else { return nil }
        let values = Array(arguments.dropFirst(flagIndex + 1).prefix(2))
        guard values.count == 2,
              let deckIndex = Int(values[0]),
              let progress = Double(values[1]),
              deckIndex >= 0,
              progress.isFinite,
              abs(progress) <= 1
        else { return nil }
        self.deckIndex = deckIndex
        self.progress = progress
    }
}
#endif
