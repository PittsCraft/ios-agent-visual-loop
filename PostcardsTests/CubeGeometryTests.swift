import CoreGraphics
import SwiftUI
import Testing
@testable import Postcards

/// Checks the cube-face transforms against the geometric model of
/// `docs/cube-transition-spec.md` §2 — the reference table there is the
/// ground truth these assertions encode.
struct CubeGeometryTests {

    private let size = CGSize(width: 390, height: 844)

    private var width: Double { size.width }
    private var height: Double { size.height }

    /// Applies a `ProjectionTransform` to a point (row-vector convention).
    private func project(_ point: CGPoint, with transform: ProjectionTransform) -> CGPoint {
        let pointX = Double(point.x)
        let pointY = Double(point.y)
        let weight = transform.m13 * pointX + transform.m23 * pointY + transform.m33
        return CGPoint(
            x: (transform.m11 * pointX + transform.m21 * pointY + transform.m31) / weight,
            y: (transform.m12 * pointX + transform.m22 * pointY + transform.m32) / weight
        )
    }

    private func transform(slot: CubeGeometry.Slot, progress: Double) -> ProjectionTransform {
        CubeGeometry.transform(
            slot: slot,
            progress: progress,
            size: size,
            hasNextDeck: true,
            hasPreviousDeck: true
        )
    }

    /// The projected corners of a face, in layout order:
    /// (0, 0), (W, 0), (0, H), (W, H).
    private func corners(slot: CubeGeometry.Slot, progress: Double) -> [CGPoint] {
        let matrix = transform(slot: slot, progress: progress)
        return [
            CGPoint(x: 0, y: 0),
            CGPoint(x: width, y: 0),
            CGPoint(x: 0, y: height),
            CGPoint(x: width, y: height)
        ].map { project($0, with: matrix) }
    }

    private func expectClose(
        _ value: Double, _ expected: Double, tolerance: Double = 1e-6,
        _ comment: Comment? = nil
    ) {
        #expect(abs(value - expected) < tolerance, comment)
    }

    // MARK: - Resting boundaries (spec §4.1)

    @Test func restingPosesAreExactlyTheScreenRectangle() {
        for (slot, progress) in [
            (CubeGeometry.Slot.current, 0.0),
            (.next, 1.0),
            (.previous, -1.0)
        ] {
            let corners = corners(slot: slot, progress: progress)
            expectClose(Double(corners[0].x), 0)
            expectClose(Double(corners[0].y), 0)
            expectClose(Double(corners[1].x), width)
            expectClose(Double(corners[3].y), height)
            expectClose(Double(corners[2].x), 0)
            expectClose(Double(corners[2].y), height)
        }
    }

    // MARK: - Reference table (spec §2, D = 3)

    @Test func seamMatchesTheReferenceTable() {
        // Spec §2 reference rows: p → (seam x_proj / W, seam height / H).
        let table: [Double: (Double, Double)] = [
            0.25: (0.7852, 1.0539),
            0.5: (0.5000, 1.0742),
            0.75: (0.2148, 1.0539)
        ]
        for (progress, (expectedX, expectedHeight)) in table {
            // The seam is the outgoing face's trailing edge (layout x = W)…
            let outgoing = transform(slot: .current, progress: progress)
            let seamTop = project(CGPoint(x: width, y: 0), with: outgoing)
            let seamBottom = project(CGPoint(x: width, y: height), with: outgoing)
            expectClose(Double(seamTop.x) / width, expectedX, tolerance: 1e-4)
            expectClose(Double(seamBottom.x) / width, expectedX, tolerance: 1e-4)
            expectClose(Double(seamBottom.y - seamTop.y) / height, expectedHeight, tolerance: 1e-4)

            // …and the incoming face's leading edge (layout x = 0) is the
            // same world edge: the faces tile with no gap.
            let incoming = transform(slot: .next, progress: progress)
            let sharedTop = project(CGPoint(x: 0, y: 0), with: incoming)
            expectClose(Double(sharedTop.x - seamTop.x), 0, tolerance: 1e-9)
            expectClose(Double(sharedTop.y - seamTop.y), 0, tolerance: 1e-9)
        }
    }

    @Test func outgoingOuterEdgeLeavesTheScreenEarly() {
        // Spec table, p = 0.25: F0's outer edge projects to −0.107·W.
        let outgoing = transform(slot: .current, progress: 0.25)
        let outerTop = project(CGPoint(x: 0, y: 0), with: outgoing)
        expectClose(Double(outerTop.x) / width, -0.107, tolerance: 1e-3)

        // Receding edges project below full height.
        let outerBottom = project(CGPoint(x: 0, y: height), with: outgoing)
        #expect(Double(outerBottom.y - outerTop.y) < height)
    }

    @Test func seamPositionIsNotALinearSweep() {
        let outgoing = transform(slot: .current, progress: 0.25)
        let seam = project(CGPoint(x: width, y: 0), with: outgoing)
        // A plain slide (or any linear mapping) would put the seam at 0.75·W.
        #expect(abs(Double(seam.x) / width - 0.75) > 0.03)
    }

    // MARK: - Symmetry (spec §4.6)

    @Test func halfwayFrameIsLeftRightSymmetric() {
        let outgoing = corners(slot: .current, progress: 0.5)
        let incoming = corners(slot: .next, progress: 0.5)
        // The outgoing face's projection mirrors the incoming face's.
        for (outCorner, inCorner) in [
            (outgoing[0], incoming[1]), (outgoing[1], incoming[0]),
            (outgoing[2], incoming[3]), (outgoing[3], incoming[2])
        ] {
            expectClose(Double(outCorner.x), width - Double(inCorner.x), tolerance: 1e-9)
            expectClose(Double(outCorner.y), Double(inCorner.y), tolerance: 1e-9)
        }
    }

    @Test func backwardIsTheExactMirrorOfForward() {
        for progress in [0.2, 0.4, 0.6, 0.8] {
            let forwardOut = corners(slot: .current, progress: progress)
            let backwardOut = corners(slot: .current, progress: -progress)
            let forwardIn = corners(slot: .next, progress: progress)
            let backwardIn = corners(slot: .previous, progress: -progress)
            // Mirroring swaps left and right layout edges.
            for (forward, backward) in [
                (forwardOut[0], backwardOut[1]), (forwardOut[1], backwardOut[0]),
                (forwardOut[2], backwardOut[3]), (forwardOut[3], backwardOut[2]),
                (forwardIn[0], backwardIn[1]), (forwardIn[1], backwardIn[0]),
                (forwardIn[2], backwardIn[3]), (forwardIn[3], backwardIn[2])
            ] {
                expectClose(Double(forward.x), width - Double(backward.x), tolerance: 1e-9)
                expectClose(Double(forward.y), Double(backward.y), tolerance: 1e-9)
            }
        }
    }

    // MARK: - Finger tracking (spec §3)

    @Test func seamAdvancesStrictlyWithTheDrag() {
        // Read the seam from whichever face is front-facing at that pose:
        // the outgoing trailing edge early, the incoming leading edge late
        // (both where they overlap — the shared-edge test proves they agree).
        var previousSeam = width
        for step in 1...99 {
            let progress = Double(step) / 100
            let matrix = progress <= 0.5
                ? transform(slot: .current, progress: progress)
                : transform(slot: .next, progress: progress)
            let edge = progress <= 0.5 ? width : 0
            let seam = Double(project(CGPoint(x: edge, y: 0), with: matrix).x)
            #expect(seam < previousSeam, "seam must move monotonically, p = \(progress)")
            previousSeam = seam
        }
    }

    // MARK: - Culling (spec §2: no mirrored content)

    @Test func backFacingFacesAreParkedOffscreen() {
        // The incoming face is back-facing until sin φ > (W/2)/(D·W + W/2),
        // i.e. p ≈ 0.0913; the outgoing face mirrors that near p = 1.
        for corner in corners(slot: .next, progress: 0.05) {
            #expect(Double(corner.x) >= width)
        }
        for corner in corners(slot: .current, progress: 0.95) {
            #expect(Double(corner.x) >= width)
        }
        // Just past the threshold both faces are live again.
        #expect(Double(corners(slot: .next, progress: 0.10)[0].x) < width)
        #expect(Double(corners(slot: .current, progress: 0.90)[1].x) < width)
    }

    @Test func facesOnTheWrongSideOfTheTurnStayHidden() {
        for corner in corners(slot: .next, progress: -0.5) {
            #expect(Double(corner.x) >= width)
        }
        for corner in corners(slot: .previous, progress: 0.5) {
            #expect(Double(corner.x) >= width)
        }
    }

    // MARK: - Rubber-band (spec §3: no cube at the edges)

    @Test func rubberBandKeepsTheFlatSlide() {
        let transform = CubeGeometry.transform(
            slot: .current,
            progress: 0.2,
            size: size,
            hasNextDeck: false,
            hasPreviousDeck: true
        )
        #expect(transform.isAffine)
        let corner = project(CGPoint(x: 0, y: 0), with: transform)
        expectClose(Double(corner.x), -0.2 * width)
        expectClose(Double(corner.y), 0)
        let lower = project(CGPoint(x: width, y: height), with: transform)
        expectClose(Double(lower.x), 0.8 * width)
        expectClose(Double(lower.y), height)
    }
}
