import SwiftUI

/// The deck-to-deck cube turn from `docs/cube-transition-spec.md` §2, exactly:
/// the outgoing and incoming decks are faces of a cube of edge `W` rotating
/// about the vertical axis `(x, z) = (W/2, -W/2)` by `φ = 90° · |p|`, seen in
/// perspective from an eye at `(W/2, D·W)`.
///
/// Because each face is a plane, its perspective image is a projective map of
/// the screen rectangle, so a single `ProjectionTransform` per face reproduces
/// the model with no approximation. The maps below are the closed forms of
/// "rotate the face, then project": a face point with layout coordinate `t`
/// (its horizontal position in the untransformed deck) sits in world space at
///
///     x(t) − W/2 = xSlope·t + xOffset        z(t) = zSlope·t + zOffset
///
/// and projects to
///
///     x' = W/2 + (x(t) − W/2)·d / (d − z(t))     d = D·W
///     y' = H/2 + (y  − H/2)·d / (d − z(t))
///
/// which is linear in homogeneous coordinates — see `FacePlane.projection`.
enum CubeGeometry {

    /// Eye distance in screen widths (`D` in the spec, frozen at calibration).
    static let eyeDistanceFactor: Double = 3

    /// A face's role relative to the transition's base deck.
    enum Slot {
        /// The base deck itself: fills the screen at rest, rotates out.
        case current
        /// The forward neighbour: the cube's right-hand face, rotates in
        /// while `progress > 0`.
        case next
        /// The backward neighbour: the cube's left-hand face, rotates in
        /// while `progress < 0`.
        case previous

        init(offset: Int) {
            self = offset < 0 ? .previous : (offset > 0 ? .next : .current)
        }
    }

    /// The projective transform placing a face for a signed progress in
    /// [-1, 1]. Faces the eye cannot see — back-facing per the spec's culling
    /// rule, or on the wrong side of the turn — are parked offscreen so no
    /// mirrored content can ever rasterise.
    ///
    /// Past the first or last deck (`hasPreviousDeck` / `hasNextDeck` false in
    /// the drag direction) the current deck keeps the flat rubber-band slide:
    /// no cube face is invented there (spec §3).
    static func transform(
        slot: Slot,
        progress: Double,
        size: CGSize,
        hasNextDeck: Bool,
        hasPreviousDeck: Bool
    ) -> ProjectionTransform {
        let width = size.width
        let half = width / 2
        let eyeDistance = eyeDistanceFactor * width
        let progress = min(max(progress, -1), 1)
        let angle = Double.pi / 2 * abs(progress)
        let sine = sin(angle)
        let cosine = cos(angle)

        switch slot {
        case .current:
            let rubberBanded = (progress > 0 && !hasNextDeck) || (progress < 0 && !hasPreviousDeck)
            if rubberBanded {
                return ProjectionTransform(CGAffineTransform(translationX: -progress * width, y: 0))
            }
            // Front-facing while the eye stays on the outside of the face's
            // plane; at the boundary the projection degenerates to a line, so
            // culling there is seamless.
            guard cosine * (eyeDistance + half) > half else { return offscreen(size: size) }
            let plane = progress >= 0
                ? FacePlane(xSlope: cosine, xOffset: -half * (cosine + sine),
                            zSlope: sine, zOffset: half * (cosine - sine - 1))
                : FacePlane(xSlope: cosine, xOffset: half * (sine - cosine),
                            zSlope: -sine, zOffset: half * (sine + cosine - 1))
            return plane.projection(size: size, eyeDistance: eyeDistance)

        case .next:
            guard progress > 0, sine * (eyeDistance + half) > half else { return offscreen(size: size) }
            let plane = FacePlane(xSlope: sine, xOffset: half * (cosine - sine),
                                  zSlope: -cosine, zOffset: half * (sine + cosine - 1))
            return plane.projection(size: size, eyeDistance: eyeDistance)

        case .previous:
            guard progress < 0, sine * (eyeDistance + half) > half else { return offscreen(size: size) }
            let plane = FacePlane(xSlope: sine, xOffset: -half * (cosine + sine),
                                  zSlope: cosine, zOffset: half * (sine - cosine - 1))
            return plane.projection(size: size, eyeDistance: eyeDistance)
        }
    }

    /// Parks an invisible face fully outside the screen.
    private static func offscreen(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 2 * size.width, y: 0))
    }
}

/// A rotated cube face as a world-space plane, `x(t) − W/2 = xSlope·t + xOffset`
/// and `z(t) = zSlope·t + zOffset` for layout coordinate `t ∈ [0, W]`.
private struct FacePlane {
    let xSlope: Double
    let xOffset: Double
    let zSlope: Double
    let zOffset: Double

    /// The perspective projection as a homogeneous 2D matrix (row-vector
    /// convention, like `CGAffineTransform`): with `w' = (d − z(t)) / d`,
    ///
    ///     x'·w' = (W/2)·w' + xSlope·t + xOffset
    ///     y'·w' = (H/2)·w' + y − H/2
    func projection(size: CGSize, eyeDistance: Double) -> ProjectionTransform {
        let halfWidth = size.width / 2
        let halfHeight = size.height / 2
        var transform = ProjectionTransform()
        transform.m13 = -zSlope / eyeDistance
        transform.m33 = (eyeDistance - zOffset) / eyeDistance
        transform.m11 = xSlope + halfWidth * transform.m13
        transform.m31 = xOffset + halfWidth * transform.m33
        transform.m12 = halfHeight * transform.m13
        transform.m32 = halfHeight * (transform.m33 - 1)
        return transform
    }
}

/// Applies the cube-face transform to a deck view. `progress` is the
/// animatable value: SwiftUI interpolates the *progress* and this effect
/// recomputes the exact model transform every frame, so animated frames follow
/// the cube's nonlinear path rather than a matrix blend.
struct CubeFaceEffect: GeometryEffect {
    let slot: CubeGeometry.Slot
    var progress: Double
    let hasNextDeck: Bool
    let hasPreviousDeck: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        CubeGeometry.transform(
            slot: slot,
            progress: progress,
            size: size,
            hasNextDeck: hasNextDeck,
            hasPreviousDeck: hasPreviousDeck
        )
    }
}
