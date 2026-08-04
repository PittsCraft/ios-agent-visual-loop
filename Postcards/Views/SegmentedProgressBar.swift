import SwiftUI

/// One segment per card. Cards already seen are full, the current one fills
/// with `progress`, the rest are empty.
struct SegmentedProgressBar: View {
    let count: Int
    let currentIndex: Int
    let progress: Double

    private let spacing: CGFloat = 4
    private let height: CGFloat = 3

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<count, id: \.self) { index in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.white.opacity(0.28))
                        Capsule()
                            .fill(.white)
                            .frame(width: geo.size.width * fill(at: index))
                    }
                }
                .frame(height: height)
            }
        }
        .animation(.linear(duration: 1.0 / 30.0), value: progress)
        .animation(.easeOut(duration: 0.18), value: currentIndex)
    }

    private func fill(at index: Int) -> Double {
        if index < currentIndex { return 1 }
        if index > currentIndex { return 0 }
        return min(max(progress, 0), 1)
    }
}
