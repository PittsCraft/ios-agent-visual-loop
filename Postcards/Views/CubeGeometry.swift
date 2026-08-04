import Foundation
import SwiftUI

/// Pure geometry for the deck-to-deck 3D cube turn defined in
/// `docs/cube-transition-spec.md` §2.
///
/// The outgoing and incoming decks are vertical faces of a cube of edge `W`
/// rotating about the axis `(x, z) = (W/2, −W/2)`, projected from an eye at
/// `(W/2, D·W)` on the screen's centre line. Everything here works in units
/// of the screen width, with the signed drag progress `p ∈ [−1, 1]` mapping
/// to a rotation of `φ = p · 90°`.
enum CubeGeometry {

    /// Eye distance in screen widths — `D` in the spec, pinned at calibration (§4).
    static let eyeDistance: Double = 3

    /// Which cube face a deck plays during a turn.
    enum Face {
        /// The deck on screen when the turn starts: `x ∈ [0, W]`, `z = 0`.
        case current
        /// The next deck: the right-hand face, `x = W`, `z ∈ [−W, 0]`.
        case next
        /// The previous deck: the left-hand face, `x = 0`, `z ∈ [−W, 0]`.
        case previous
    }

    /// A face's initial position relative to the rotation axis, in units of
    /// `W`, linear in the content fraction `fraction ∈ [0, 1]` (left edge →
    /// right edge of the face's own content): `u = uStart + uSlope·fraction`
    /// along screen x, `w = wStart + wSlope·fraction` along z toward the
    /// viewer.
    private struct FaceCoefficients {
        let uStart: Double
        let uSlope: Double
        let wStart: Double
        let wSlope: Double
    }

    private static func coefficients(for face: Face) -> FaceCoefficients {
        switch face {
        case .current: FaceCoefficients(uStart: -0.5, uSlope: 1, wStart: 0.5, wSlope: 0)
        case .next: FaceCoefficients(uStart: 0.5, uSlope: 0, wStart: 0.5, wSlope: -1)
        case .previous: FaceCoefficients(uStart: -0.5, uSlope: 0, wStart: -0.5, wSlope: 1)
        }
    }

    /// Signed rotation angle for a drag progress: `φ = p · 90°`, in radians.
    static func angle(for progress: Double) -> Double {
        progress * .pi / 2
    }

    /// The face point at `fraction`, rotated by the progress angle, as its
    /// in-plane screen offset from the axis (`xRel`, units of `W`) and its
    /// depth `z` relative to the screen plane (positive toward the viewer).
    private static func rotated(
        _ face: Face, fraction: Double, progress: Double
    ) -> (xRel: Double, depth: Double) {
        let angle = angle(for: progress)
        let coef = coefficients(for: face)
        let planeU = coef.uStart + coef.uSlope * fraction
        let planeW = coef.wStart + coef.wSlope * fraction
        let xRel = planeU * cos(angle) - planeW * sin(angle)
        let depth = planeU * sin(angle) + planeW * cos(angle) - 0.5
        return (xRel, depth)
    }

    /// Projected screen x of the face point at `fraction`, in units of `W`.
    static func projectedX(of face: Face, fraction: Double, progress: Double) -> Double {
        let point = rotated(face, fraction: fraction, progress: progress)
        return 0.5 + point.xRel * eyeDistance / (eyeDistance - point.depth)
    }

    /// Projected height of the face's vertical edge at `fraction`, as a
    /// factor of the screen height.
    static func projectedHeightFactor(of face: Face, fraction: Double, progress: Double) -> Double {
        let point = rotated(face, fraction: fraction, progress: progress)
        return eyeDistance / (eyeDistance - point.depth)
    }

    /// Whether the face shows its front to the eye. Spec §2: a face is
    /// rendered only while front-facing; no mirrored content may ever appear.
    /// Because of perspective this flips slightly before `φ = 90°`.
    static func isFrontFacing(_ face: Face, progress: Double) -> Bool {
        let angle = angle(for: progress)
        let coef = coefficients(for: face)
        // The outward normal before rotation is the face direction turned
        // +90° in the (u, w) plane: (−wSlope, uSlope). The rotated face lies
        // in the plane n·q = 1/2 (relative to the axis); the eye, at relative
        // coordinates (0, D + 1/2), must be on the outer side of that plane.
        let normalU = -coef.wSlope
        let normalW = coef.uSlope
        let rotatedNormalW = normalU * sin(angle) + normalW * cos(angle)
        return rotatedNormalW * (eyeDistance + 0.5) > 0.5
    }

    /// The projective transform mapping a face's local rect
    /// `[0, width] × [0, height]` to its on-screen trapezoid at `progress`,
    /// with the face's frame aligned to the screen's bounds.
    static func projection(of face: Face, progress: Double, size: CGSize) -> ProjectionTransform {
        let width = Double(size.width)
        let height = Double(size.height)
        let leftEdge = rotated(face, fraction: 0, progress: progress)
        let rightEdge = rotated(face, fraction: 1, progress: progress)
        let xSlope = rightEdge.xRel - leftEdge.xRel
        let depthSlope = rightEdge.depth - leftEdge.depth
        // Perspective divisor 1 − z/D, linear in the local x (in points).
        let divisorSlope = -depthSlope / (eyeDistance * width)
        let divisorStart = 1 - leftEdge.depth / eyeDistance
        var transform = ProjectionTransform()
        transform.m13 = divisorSlope
        transform.m23 = 0
        transform.m33 = divisorStart
        // xProj·divisor = W/2·divisor + W·xRel(x/W), linear in x.
        transform.m11 = xSlope + width / 2 * divisorSlope
        transform.m21 = 0
        transform.m31 = width * leftEdge.xRel + width / 2 * divisorStart
        // y scales about the vertical centre by the same perspective factor.
        transform.m12 = height / 2 * divisorSlope
        transform.m22 = 1
        transform.m32 = height / 2 * (divisorStart - 1)
        return transform
    }
}
