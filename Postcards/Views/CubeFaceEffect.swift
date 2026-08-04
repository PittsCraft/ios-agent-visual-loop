import SwiftUI

/// Renders a deck as one face of the transition cube of
/// `docs/cube-transition-spec.md` §2: the two decks are faces of a cube of
/// edge `W` rotating about the vertical axis `(W/2, −W/2)`, projected from an
/// eye at `(W/2, D·W)`.
///
/// `unitOffset` is the deck's offset from the continuous strip position
/// `deckIndex + dragProgress`, in screen widths. `0` is this deck at rest
/// filling the screen; offsets in `[−1, 0)` make it the cube's left face,
/// turned away by `90° · |offset|`; offsets in `(0, 1]` its right face. The
/// value is the effect's animatable data, so settle animations and the cube
/// ramp interpolate through the exact same geometry as a live drag.
///
/// Back-facing poses (a face turned past edge-on relative to the eye) are
/// parked offscreen: no mirrored content may ever appear.
struct CubeFaceEffect: GeometryEffect {
    /// Eye distance in units of the screen width — `D = 3`, pinned at
    /// calibration (spec §7).
    static let eyeDistance = 3.0

    var unitOffset: Double

    var animatableData: Double {
        get { unitOffset }
        set { unitOffset = newValue }
    }

    /// A vertical face edge: horizontal position and depth in units of `W`
    /// (`depth` positive toward the viewer).
    private struct Edge {
        let position: Double
        let depth: Double

        /// Perspective projection onto the screen plane, units of `W`.
        var projected: Double {
            0.5 + (position - 0.5) * eyeDistance / (eyeDistance - depth)
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let clamped = min(max(unitOffset, -1), 1)
        // How far the cube has turned, and which face this deck is on.
        let phi = (clamped <= 0 ? -clamped : 1 - clamped) * .pi / 2
        let sine = sin(phi)
        let cosine = cos(phi)

        // The three vertical cube edges at angle phi (spec §2 table); the
        // left face spans A→B, the right face B→C.
        let edgeA = Edge(position: 0.5 * (1 - cosine - sine), depth: 0.5 * (cosine - sine - 1))
        let edgeB = Edge(position: 0.5 * (1 + cosine - sine), depth: 0.5 * (sine + cosine - 1))
        let edgeC = Edge(position: 0.5 * (1 + cosine + sine), depth: 0.5 * (sine - cosine - 1))
        let (leftEdge, rightEdge) = clamped <= 0 ? (edgeA, edgeB) : (edgeB, edgeC)

        // Front-facing means the projected edges keep their screen order;
        // past edge-on the projection would show mirrored content, so cull.
        guard leftEdge.projected < rightEdge.projected else {
            return ProjectionTransform(CGAffineTransform(translationX: size.width * 2, y: 0))
        }

        return Self.projection(from: leftEdge, to: rightEdge, size: size)
    }

    /// Homography mapping the face's local coordinates onto its projected
    /// trapezoid. For local `(px, py)` and texture coordinate `u = px / W`,
    /// the projective depth term is `w(u) = eye − z(u)`, affine in `u`, and
    ///
    ///     X·w = (b/2 + D·Δx)·px + W·(a/2 + D·(x₀ − 1/2))
    ///     Y·w = (H·b / 2W)·px + D·py + (H/2)·(a − D)
    ///
    /// with `a = D − z₀`, `b = z₀ − z₁`, `Δx = x₁ − x₀`. Normalised by `a`
    /// so the rest pose is the exact identity.
    private static func projection(from leftEdge: Edge, to rightEdge: Edge, size: CGSize) -> ProjectionTransform {
        let near = eyeDistance - leftEdge.depth
        let depthStep = leftEdge.depth - rightEdge.depth
        let span = rightEdge.position - leftEdge.position

        var transform = ProjectionTransform()
        transform.m11 = (0.5 * depthStep + eyeDistance * span) / near
        transform.m12 = size.height * depthStep / (2 * size.width) / near
        transform.m13 = depthStep / size.width / near
        transform.m21 = 0
        transform.m22 = eyeDistance / near
        transform.m23 = 0
        transform.m31 = size.width * (0.5 * near + eyeDistance * (leftEdge.position - 0.5)) / near
        transform.m32 = size.height * (near - eyeDistance) / 2 / near
        transform.m33 = 1
        return transform
    }
}
