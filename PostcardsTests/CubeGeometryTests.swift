import CoreGraphics
import SwiftUI
import Testing
@testable import Postcards

struct CubeGeometryTests {

    /// Applies a projective transform to a point, including the perspective divide.
    private func apply(_ transform: ProjectionTransform, to point: CGPoint) -> CGPoint {
        let mappedX = transform.m11 * point.x + transform.m21 * point.y + transform.m31
        let mappedY = transform.m12 * point.x + transform.m22 * point.y + transform.m32
        let divisor = transform.m13 * point.x + transform.m23 * point.y + transform.m33
        return CGPoint(x: mappedX / divisor, y: mappedY / divisor)
    }

    // MARK: - Spec §2 reference values (D = 3)

    private struct SpecRow {
        let progress: Double
        let seamX: Double
        let seamHeightFactor: Double
    }

    @Test func seamMatchesTheSpecReferenceTable() {
        let table = [
            SpecRow(progress: 0, seamX: 1, seamHeightFactor: 1),
            SpecRow(progress: 0.25, seamX: 0.7852, seamHeightFactor: 1.0539),
            SpecRow(progress: 0.5, seamX: 0.5, seamHeightFactor: 1.0742),
            SpecRow(progress: 0.75, seamX: 0.2148, seamHeightFactor: 1.0539),
            SpecRow(progress: 1, seamX: 0, seamHeightFactor: 1)
        ]
        for row in table {
            let seamX = CubeGeometry.projectedX(of: .current, fraction: 1, progress: row.progress)
            let height = CubeGeometry.projectedHeightFactor(of: .current, fraction: 1, progress: row.progress)
            #expect(abs(seamX - row.seamX) < 0.0001)
            #expect(abs(height - row.seamHeightFactor) < 0.0001)
        }
    }

    @Test func outgoingOuterEdgeLeavesTheScreenAlmostImmediately() {
        let outerX = CubeGeometry.projectedX(of: .current, fraction: 0, progress: 0.25)
        #expect(abs(outerX - -0.107) < 0.0005)
        #expect(CubeGeometry.projectedHeightFactor(of: .current, fraction: 0, progress: 0.25) < 1)
    }

    @Test func facesShareTheSeamEdgeExactly() {
        for step in 0...20 {
            let progress = Double(step) / 20
            let outgoing = CubeGeometry.projectedX(of: .current, fraction: 1, progress: progress)
            let incoming = CubeGeometry.projectedX(of: .next, fraction: 0, progress: progress)
            #expect(abs(outgoing - incoming) < 1e-9)
        }
    }

    @Test func backwardTurnMirrorsForward() {
        for step in 0...20 {
            let progress = Double(step) / 20
            let forwardSeam = CubeGeometry.projectedX(of: .current, fraction: 1, progress: progress)
            let backwardSeam = CubeGeometry.projectedX(of: .current, fraction: 0, progress: -progress)
            #expect(abs(backwardSeam - (1 - forwardSeam)) < 1e-9)

            let previousOuter = CubeGeometry.projectedX(of: .previous, fraction: 0, progress: -progress)
            let nextOuter = CubeGeometry.projectedX(of: .next, fraction: 1, progress: progress)
            #expect(abs(previousOuter - (1 - nextOuter)) < 1e-9)
        }
    }

    // MARK: - Spec §3 finger tracking

    @Test func seamTracksTheDragMonotonically() {
        var previousX = CubeGeometry.projectedX(of: .current, fraction: 1, progress: 0)
        for step in 1...100 {
            let seamX = CubeGeometry.projectedX(of: .current, fraction: 1, progress: Double(step) / 100)
            #expect(seamX < previousX)
            previousX = seamX
        }
    }

    // MARK: - Culling

    @Test func outgoingFaceCullsAsItPassesEdgeOnNearNinetyDegrees() {
        // Edge-on to the eye at cos φ = 1/(2·D + 1), i.e. |p| ≈ 0.9087.
        #expect(CubeGeometry.isFrontFacing(.current, progress: 0))
        #expect(CubeGeometry.isFrontFacing(.current, progress: 0.9))
        #expect(!CubeGeometry.isFrontFacing(.current, progress: 0.92))
        #expect(CubeGeometry.isFrontFacing(.current, progress: -0.9))
        #expect(!CubeGeometry.isFrontFacing(.current, progress: -0.92))
    }

    @Test func incomingFaceStaysCulledUntilItActuallyFacesTheEye() {
        // Front-facing from sin φ = 1/(2·D + 1), i.e. |p| ≈ 0.0913: before
        // that the right-hand face would project mirrored.
        #expect(!CubeGeometry.isFrontFacing(.next, progress: 0))
        #expect(!CubeGeometry.isFrontFacing(.next, progress: 0.05))
        #expect(CubeGeometry.isFrontFacing(.next, progress: 0.1))
        #expect(CubeGeometry.isFrontFacing(.next, progress: 1))
        #expect(!CubeGeometry.isFrontFacing(.next, progress: -0.5))

        #expect(!CubeGeometry.isFrontFacing(.previous, progress: 0))
        #expect(!CubeGeometry.isFrontFacing(.previous, progress: -0.05))
        #expect(CubeGeometry.isFrontFacing(.previous, progress: -0.1))
        #expect(CubeGeometry.isFrontFacing(.previous, progress: -1))
        #expect(!CubeGeometry.isFrontFacing(.previous, progress: 0.5))
    }

    // MARK: - Projection transform

    @Test func projectionIsIdentityWhenAFaceFillsTheScreen() {
        let size = CGSize(width: 390, height: 844)
        let cases: [(CubeGeometry.Face, Double)] = [(.current, 0), (.next, 1), (.previous, -1)]
        let corners = [
            CGPoint(x: 0, y: 0), CGPoint(x: 390, y: 0),
            CGPoint(x: 0, y: 844), CGPoint(x: 390, y: 844)
        ]
        for (face, progress) in cases {
            let transform = CubeGeometry.projection(of: face, progress: progress, size: size)
            for corner in corners {
                let mapped = apply(transform, to: corner)
                #expect(abs(mapped.x - corner.x) < 1e-6)
                #expect(abs(mapped.y - corner.y) < 1e-6)
            }
        }
    }

    @Test func projectionMatrixMatchesTheEdgeFormulas() {
        let size = CGSize(width: 400, height: 800)
        for progress in [0.15, 0.5, 0.85, -0.4] {
            for face in [CubeGeometry.Face.current, .next, .previous] {
                let transform = CubeGeometry.projection(of: face, progress: progress, size: size)
                for fraction in [0.0, 0.5, 1.0] {
                    let expectedX = CubeGeometry.projectedX(
                        of: face, fraction: fraction, progress: progress
                    ) * 400
                    let factor = CubeGeometry.projectedHeightFactor(
                        of: face, fraction: fraction, progress: progress
                    )
                    let top = apply(transform, to: CGPoint(x: fraction * 400, y: 0))
                    let bottom = apply(transform, to: CGPoint(x: fraction * 400, y: 800))
                    #expect(abs(top.x - expectedX) < 1e-6)
                    #expect(abs(top.y - (400 - factor * 400)) < 1e-6)
                    #expect(abs(bottom.x - expectedX) < 1e-6)
                    #expect(abs(bottom.y - (400 + factor * 400)) < 1e-6)
                }
            }
        }
    }
}
