import SwiftUI

/// Places one deck of the strip for a given drag progress: normally as a
/// face of the rotating cube (spec §2–3), or as the flat, damped slide when
/// the drag rubber-bands past the first or last deck — no cube face exists
/// beyond the strip, so the rubber-band stays a plain translation.
///
/// `progress` is the animatable input: settle and roll animations
/// interpolate it per frame, so every frame follows the exact cube path
/// (the spec's model formulas, not a blended matrix) and back-face culling
/// flips at the exact edge-on angle mid-animation.
struct CubeFaceModifier: ViewModifier, Animatable {
    var progress: Double
    let face: CubeGeometry.Face
    /// Whether a deck exists on either side; when the drag direction has no
    /// neighbour the current face falls back to the flat rubber-band slide.
    let hasNextDeck: Bool
    let hasPreviousDeck: Bool
    let size: CGSize

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .projectionEffect(transform)
            .opacity(isVisible ? 1 : 0)
    }

    private var isRubberBanding: Bool {
        face == .current &&
            ((progress > 0 && !hasNextDeck) || (progress < 0 && !hasPreviousDeck))
    }

    private var isVisible: Bool {
        isRubberBanding || CubeGeometry.isFrontFacing(face, progress: progress)
    }

    private var transform: ProjectionTransform {
        if isRubberBanding {
            ProjectionTransform(CGAffineTransform(translationX: -progress * size.width, y: 0))
        } else {
            CubeGeometry.projection(of: face, progress: progress, size: size)
        }
    }
}
