import SwiftUI

/// Places one deck face on the transition cube of
/// `docs/cube-transition-spec.md` §2.
///
/// A face whose strip offset is `offset` (`0` = resting deck, `+1` = next
/// deck, `-1` = previous deck) is the cube's front face rotated by
/// `-offset · 90°` about the cube's central vertical axis
/// `(x, z) = (W/2, -W/2)`, seen from an eye at `(W/2, H/2, D·W)` projecting
/// onto the screen plane `z = 0`. A rotated planar face maps to the screen
/// by a homography, so the whole placement is a single
/// `ProjectionTransform`.
///
/// Past the first or last deck the drag is not a cube turn but the plain
/// damped slide (§3, rubber-band). `dragProgress` rides along as animatable
/// state so the flat path stays flat for the whole snap-back, not just until
/// the model's target value reaches zero.
struct CubeFaceEffect: GeometryEffect {
    /// Eye distance in screen widths — `D` in the spec, frozen at calibration (§7).
    static let eyeDistance: Double = 3

    /// Strip offset of this face: `deckIndex - currentDeckIndex - dragProgress`.
    var offset: Double
    /// The model's live drag progress, used to detect the rubber-band.
    var dragProgress: Double
    /// True when there is no next deck to turn to.
    let blockedForward: Bool
    /// True when there is no previous deck to turn to.
    let blockedBackward: Bool

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(offset, dragProgress) }
        set {
            offset = newValue.first
            dragProgress = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        isRubberBanding ? flatSlide(size: size) : cubeFace(size: size)
    }

    /// Beyond the strip's ends the drag stays a flat slide; no cube face is
    /// invented there (§3).
    private var isRubberBanding: Bool {
        (dragProgress > 0 && blockedForward) || (dragProgress < 0 && blockedBackward)
    }

    private func flatSlide(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: offset * size.width, y: 0))
    }

    private func cubeFace(size: CGSize) -> ProjectionTransform {
        let width = size.width
        let angle = -offset * .pi / 2
        let cosAngle = cos(angle)
        let sinAngle = sin(angle)

        // The face's plane sweeps through the eye when cos(angle) falls to
        // 1/(2·D + 1) (≈ 81.8° for D = 3). From there on the face is
        // back-facing and must not render, or mirrored content would appear
        // (§2). At the crossing the face projects to a zero-width line, so
        // dropping it is seamless.
        guard cosAngle * (2 * Self.eyeDistance + 1) > 1 else {
            return offscreen(size: size)
        }

        // Rotating the front face by `angle` about the cube's axis puts the
        // content point `(u, v)` at height `v` and (§2's edge table,
        // extended to every `u`):
        //   x(u) - W/2 = cos·u - (W/2)(cos + sin)
        //   z(u)       = sin·u + (W/2)(cos - sin - 1)
        let xSlope = cosAngle
        let xBase = -width / 2 * (cosAngle + sinAngle)
        let zSlope = sinAngle
        let zBase = width / 2 * (cosAngle - sinAngle - 1)

        // Perspective projection from the eye (§2):
        //   X = W/2 + (x - W/2) / w
        //   Y = H/2 + (v - H/2) / w
        //   w(u) = 1 - z(u)/(D·W)
        // which in homogeneous coordinates is the homography below.
        let weightSlope = -zSlope / (Self.eyeDistance * width)
        let weightBase = 1 - zBase / (Self.eyeDistance * width)

        let halfWidth = width / 2
        let halfHeight = size.height / 2
        var transform = ProjectionTransform()
        transform.m11 = xSlope + halfWidth * weightSlope
        transform.m21 = 0
        transform.m31 = xBase + halfWidth * weightBase
        transform.m12 = halfHeight * weightSlope
        transform.m22 = 1
        transform.m32 = halfHeight * (weightBase - 1)
        transform.m13 = weightSlope
        transform.m23 = 0
        transform.m33 = weightBase
        return transform
    }

    /// A culled (back-facing) face is parked fully off-screen.
    private func offscreen(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: size.width * 4, y: 0))
    }
}
