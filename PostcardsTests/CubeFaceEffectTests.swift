import CoreGraphics
import SwiftUI
import Testing
@testable import Postcards

/// Pins `CubeFaceEffect` to the geometric model of
/// `docs/cube-transition-spec.md` §2, including the spec's reference values
/// for D = 3 and the mirror symmetry of backward navigation.
struct CubeFaceEffectTests {

    private let width = 300.0
    private let height = 650.0

    /// Where the effect's transform sends a point of the face's local space.
    private func project(offset: Double, localX: Double, localY: Double) -> (x: Double, y: Double) {
        let transform = CubeFaceEffect(unitOffset: offset)
            .effectValue(size: CGSize(width: width, height: height))
        let divisor = transform.m13 * localX + transform.m23 * localY + transform.m33
        return (
            (transform.m11 * localX + transform.m21 * localY + transform.m31) / divisor,
            (transform.m12 * localX + transform.m22 * localY + transform.m32) / divisor
        )
    }

    @Test func restPoseIsTheExactIdentity() {
        let transform = CubeFaceEffect(unitOffset: 0)
            .effectValue(size: CGSize(width: width, height: height))
        #expect(abs(transform.m11 - 1) < 1e-12)
        #expect(abs(transform.m22 - 1) < 1e-12)
        #expect(abs(transform.m33 - 1) < 1e-12)
        #expect(abs(transform.m12) < 1e-12)
        #expect(abs(transform.m13) < 1e-12)
        #expect(abs(transform.m21) < 1e-12)
        #expect(abs(transform.m23) < 1e-12)
        #expect(abs(transform.m31) < 1e-12)
        #expect(abs(transform.m32) < 1e-12)
    }

    @Test func backFacingPosesLandFullyOffscreen() {
        for offset in [-1.0, 1.0] {
            for (localX, localY) in [(0.0, 0.0), (width, 0.0), (0.0, height), (width, height)] {
                let point = project(offset: offset, localX: localX, localY: localY)
                #expect(point.x >= width, "offset \(offset) leaves content on screen")
            }
        }
    }

    /// A row of the spec §2 reference table for D = 3.
    struct SeamReference: Sendable {
        let progress: Double
        let seam: Double
        let seamHeight: Double
    }

    /// Spec §2 reference table: seam position and projected seam height.
    @Test(arguments: [
        SeamReference(progress: 0.25, seam: 0.7852, seamHeight: 1.0539),
        SeamReference(progress: 0.5, seam: 0.5, seamHeight: 1.0742),
        SeamReference(progress: 0.75, seam: 0.2148, seamHeight: 1.0539)
    ])
    func seamMatchesTheSpecReferenceValues(_ reference: SeamReference) {
        // The outgoing face's trailing local edge is the seam …
        let seam = project(offset: -reference.progress, localX: width, localY: 0)
        #expect(abs(seam.x / width - reference.seam) < 6e-4)
        #expect(abs(seam.y / height - (1 - reference.seamHeight) / 2) < 6e-4)

        // … and the incoming face's leading local edge is the same seam.
        let shared = project(offset: 1 - reference.progress, localX: 0, localY: height)
        #expect(abs(shared.x / width - reference.seam) < 6e-4)
        #expect(abs(shared.y / height - (1 + reference.seamHeight) / 2) < 6e-4)
    }

    @Test func outgoingOuterEdgeLeavesTheScreenAndRecedes() {
        // Spec §2: at p = 0.25 the outgoing outer edge sits at −0.107 · W.
        let outer = project(offset: -0.25, localX: 0, localY: 0)
        #expect(abs(outer.x / width - -0.107) < 1e-3)
        // Receding edges project shorter than the screen: the top edge drops
        // below y = 0 while the seam rises above it.
        #expect(outer.y > 0)
    }

    /// Backward navigation is the exact mirror: the left face at progress `p`
    /// and the right face at `p` map mirrored points to mirrored points.
    @Test(arguments: [0.25, 0.5, 0.75])
    func leftAndRightFacesAreMirrors(_ progress: Double) {
        for (localX, localY) in [(0.0, 0.0), (width * 0.3, height * 0.8), (width, height * 0.5)] {
            let left = project(offset: -progress, localX: localX, localY: localY)
            let right = project(offset: progress, localX: width - localX, localY: localY)
            #expect(abs((width - right.x) - left.x) < 1e-9)
            #expect(abs(right.y - left.y) < 1e-9)
        }
    }

    /// Finger tracking (spec §3): the seam advances strictly with the drag,
    /// sampled across the outgoing face's whole front-facing range (it culls
    /// as it passes edge-on relative to the eye, near φ = 90°).
    @Test func seamSweepsMonotonically() {
        var previous = Double.infinity
        for step in 0...36 {
            let seam = project(offset: -Double(step) / 40, localX: width, localY: height / 2).x
            #expect(seam < previous)
            previous = seam
        }
    }
}
