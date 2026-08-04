import CoreGraphics
import SwiftUI
import Testing
@testable import Postcards

/// Checks `CubeFaceEffect` against the reference geometry of
/// `docs/cube-transition-spec.md` §2 (D = 3): boundary exactness, the seam
/// table, forward/backward mirroring, monotonicity, back-face culling and
/// the rubber-band's flat slide.
struct CubeFaceEffectTests {

    private let size = CGSize(width: 390, height: 844)

    /// One row of §2's reference table: progress, seam x (units of W) and
    /// projected seam height (units of H).
    private struct ReferenceRow {
        let progress: Double
        let seamX: Double
        let seamHeight: Double
    }

    private let referenceTable = [
        ReferenceRow(progress: 0.25, seamX: 0.7852, seamHeight: 1.0539),
        ReferenceRow(progress: 0.50, seamX: 0.5000, seamHeight: 1.0742),
        ReferenceRow(progress: 0.75, seamX: 0.2148, seamHeight: 1.0539)
    ]

    private func effect(
        offset: Double,
        dragProgress: Double = 0,
        blockedForward: Bool = false,
        blockedBackward: Bool = false
    ) -> CubeFaceEffect {
        CubeFaceEffect(
            offset: offset,
            dragProgress: dragProgress,
            blockedForward: blockedForward,
            blockedBackward: blockedBackward
        )
    }

    /// Applies the homography the way the renderer does.
    private func project(_ point: CGPoint, with transform: ProjectionTransform) -> CGPoint {
        let numeratorX = transform.m11 * point.x + transform.m21 * point.y + transform.m31
        let numeratorY = transform.m12 * point.x + transform.m22 * point.y + transform.m32
        let weight = transform.m13 * point.x + transform.m23 * point.y + transform.m33
        return CGPoint(x: numeratorX / weight, y: numeratorY / weight)
    }

    /// Screen x of the seam at forward progress `progress`, read from the
    /// incoming face's leading edge.
    private func seamX(atProgress progress: Double) -> CGFloat {
        let transform = effect(offset: 1 - progress).effectValue(size: size)
        return project(CGPoint(x: 0, y: 0), with: transform).x
    }

    // MARK: - Boundary exactness (§4.1)

    @Test func restingFaceIsTheExactIdentity() {
        let transform = effect(offset: 0).effectValue(size: size)
        let corners = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: size.width, y: 0),
            CGPoint(x: 0, y: size.height),
            CGPoint(x: size.width, y: size.height)
        ]
        for corner in corners {
            let projected = project(corner, with: transform)
            #expect(abs(projected.x - corner.x) < 1e-9)
            #expect(abs(projected.y - corner.y) < 1e-9)
        }
    }

    // MARK: - Seam position and height profile (§4.2, §4.3)

    @Test func seamMatchesTheSpecReferenceTable() {
        for row in referenceTable {
            let incoming = effect(offset: 1 - row.progress).effectValue(size: size)
            let seamTop = project(CGPoint(x: 0, y: 0), with: incoming)
            let seamBottom = project(CGPoint(x: 0, y: size.height), with: incoming)

            #expect(abs(seamTop.x - row.seamX * size.width) < 0.05)
            #expect(abs(seamBottom.x - row.seamX * size.width) < 0.05)
            #expect(abs((seamBottom.y - seamTop.y) - row.seamHeight * size.height) < 0.1)
            // The seam bulges toward the viewer, centred vertically.
            #expect(abs(seamTop.y + seamBottom.y - size.height) < 1e-6)
        }
    }

    @Test func bothFacesShareTheSeamExactly() {
        for row in referenceTable {
            let outgoing = effect(offset: -row.progress).effectValue(size: size)
            let incoming = effect(offset: 1 - row.progress).effectValue(size: size)
            for yValue in [0.0, size.height / 2, size.height] {
                let outgoingEdge = project(CGPoint(x: size.width, y: yValue), with: outgoing)
                let incomingEdge = project(CGPoint(x: 0, y: yValue), with: incoming)
                #expect(abs(outgoingEdge.x - incomingEdge.x) < 1e-6)
                #expect(abs(outgoingEdge.y - incomingEdge.y) < 1e-6)
            }
        }
    }

    @Test func outerEdgesRecedeBehindTheScreenPlane() {
        // §2: the outer edges project below full height, the seam above it.
        let incoming = effect(offset: 0.5).effectValue(size: size)
        let outerTop = project(CGPoint(x: size.width, y: 0), with: incoming)
        let outerBottom = project(CGPoint(x: size.width, y: size.height), with: incoming)
        #expect(outerBottom.y - outerTop.y < size.height)
    }

    // MARK: - Symmetry (§4.6)

    @Test func backwardIsTheExactMirrorOfForward() {
        for row in referenceTable {
            // Backward at progress p: the previous deck comes in from the
            // left; its trailing edge is the seam.
            let incoming = effect(offset: -(1 - row.progress)).effectValue(size: size)
            let seamTop = project(CGPoint(x: size.width, y: 0), with: incoming)
            let seamBottom = project(CGPoint(x: size.width, y: size.height), with: incoming)

            #expect(abs(seamTop.x - (1 - row.seamX) * size.width) < 0.05)
            #expect(abs((seamBottom.y - seamTop.y) - row.seamHeight * size.height) < 0.1)
        }
    }

    @Test func halfTurnFrameIsLeftRightSymmetric() {
        let outgoing = effect(offset: -0.5).effectValue(size: size)
        let incoming = effect(offset: 0.5).effectValue(size: size)
        for yValue in [0.0, size.height] {
            let outgoingOuter = project(CGPoint(x: 0, y: yValue), with: outgoing)
            let incomingOuter = project(CGPoint(x: size.width, y: yValue), with: incoming)
            #expect(abs(outgoingOuter.x - (size.width - incomingOuter.x)) < 1e-6)
            #expect(abs(outgoingOuter.y - incomingOuter.y) < 1e-6)
        }
    }

    // MARK: - Finger tracking (§3)

    @Test func seamAdvancesStrictlyWithTheDrag() {
        // From p = 0.1 on the incoming face is front-facing; before that the
        // seam is read off the outgoing face, culled here.
        var previous = seamX(atProgress: 0.1)
        for step in 11...99 {
            let current = seamX(atProgress: Double(step) / 100)
            #expect(current < previous)
            previous = current
        }
    }

    // MARK: - Culling (§2)

    @Test func faceIsCulledOnceItTurnsPastTheEyePlane() {
        // The face plane crosses the eye at cos φ = 1/7, i.e. |offset| ≈ 0.909.
        for offset in [0.92, -0.92, 1.0, -1.0] {
            let transform = effect(offset: offset).effectValue(size: size)
            for corner in [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: size.height)] {
                #expect(project(corner, with: transform).x >= size.width)
            }
        }
    }

    @Test func faceStillRendersJustBeforeTheEyePlane() {
        let transform = effect(offset: 0.9).effectValue(size: size)
        let leading = project(CGPoint(x: 0, y: 0), with: transform)
        #expect(leading.x > 0 && leading.x < size.width)
    }

    // MARK: - Rubber-band (§3)

    @Test func blockedDirectionsSlideFlat() {
        struct BandedCase {
            let dragProgress: Double
            let blockedForward: Bool
            let blockedBackward: Bool
        }
        let cases = [
            BandedCase(dragProgress: 0.2, blockedForward: true, blockedBackward: false),
            BandedCase(dragProgress: -0.2, blockedForward: false, blockedBackward: true)
        ]
        for banded in cases {
            let transform = effect(
                offset: -banded.dragProgress,
                dragProgress: banded.dragProgress,
                blockedForward: banded.blockedForward,
                blockedBackward: banded.blockedBackward
            ).effectValue(size: size)
            let projected = project(CGPoint(x: 100, y: 200), with: transform)
            #expect(abs(projected.x - (100 - banded.dragProgress * size.width)) < 1e-9)
            #expect(abs(projected.y - 200) < 1e-9)
        }
    }

    @Test func unblockedDirectionsTurnTheCubeEvenAtTheStripEnds() {
        // On the last deck a backward drag is still a cube turn: the
        // previous face's seam edge bulges past the top of the screen.
        let transform = effect(offset: -0.7, dragProgress: -0.3, blockedForward: true).effectValue(size: size)
        let seamTop = project(CGPoint(x: size.width, y: 0), with: transform)
        #expect(seamTop.y < 0)
    }
}
