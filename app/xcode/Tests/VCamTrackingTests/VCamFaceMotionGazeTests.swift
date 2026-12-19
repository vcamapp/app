import simd
import Testing
import VCamMotionV1
@testable import VCamTrackingCore

@Suite
struct VCamFaceMotionGazeTests {
    private static func face(_ blendShape: BlendShape, gazeScale: GazeScale = .vcamMotion) -> VCamFaceMotion {
        VCamFaceMotion(head: .init(translation: .zero, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)),
                       blendShape: blendShape, gazeScale: gazeScale)
    }

    /// A face as ARKit reports it: both eyes look at `lookAtPoint`, turned toward each other by `vergence`
    private static func arKitShape(lookAtPoint: SIMD2<Float>, vergence: Float = 0, blink: Float = 0) -> BlendShape {
        var shape = BlendShape(lookAtPoint: lookAtPoint)
        let left = GazeScale.vcamMotion.shapeWeights(of: lookAtPoint + SIMD2(vergence, 0))
        let right = GazeScale.vcamMotion.shapeWeights(of: lookAtPoint - SIMD2(vergence, 0))
        (shape.eyeLookInLeft, shape.eyeLookOutLeft) = (max(left.x, 0), max(-left.x, 0))
        (shape.eyeLookOutRight, shape.eyeLookInRight) = (max(right.x, 0), max(-right.x, 0))
        (shape.eyeLookUpLeft, shape.eyeLookDownLeft) = (max(left.y, 0), max(-left.y, 0))
        (shape.eyeLookUpRight, shape.eyeLookDownRight) = (max(right.y, 0), max(-right.y, 0))
        (shape.eyeBlinkLeft, shape.eyeBlinkRight) = (blink, blink)
        return shape
    }

    private static func distance(_ lhs: BlendShape, _ rhs: BlendShape) -> Float {
        BlendShape.wireOrder.map { abs(lhs[keyPath: $0] - rhs[keyPath: $0]) }.reduce(0, max)
            + simd_distance(lhs.lookAtPoint, rhs.lookAtPoint)
    }

    /// Crossed eyes stay crossed, and the shapes are the ones ARKit gives the new direction
    @Test(arguments: [SIMD2<Float>(0, 0), SIMD2(0.6, 0.8), SIMD2(-0.4, -1.2)])
    func theShapesTurnWithTheGaze(target: SIMD2<Float>) {
        let face = Self.face(Self.arKitShape(lookAtPoint: SIMD2(0.2, -1.5), vergence: 0.3)).looking(at: target)
        var expected = Self.arKitShape(lookAtPoint: target, vergence: 0.3)
        // The eyes of the source are open, and looking further up leaves them so
        (expected.eyeBlinkLeft, expected.eyeBlinkRight) = (face.blendShape.eyeBlinkLeft, face.blendShape.eyeBlinkRight)
        #expect(Self.distance(face.blendShape, expected) < 1e-4)
    }

    /// The avatar's blink is the one the person made, whichever way the gaze is turned
    @Test(arguments: [SIMD2<Float>(0, 0), SIMD2(0, -3)])
    func turningTheGazeKeepsTheBlink(target: SIMD2<Float>) {
        let face = Self.face(Self.arKitShape(lookAtPoint: SIMD2(0, -1.5), blink: 0.6))
        let blink = face.compensatedBlendShape.eyeBlinkLeft
        #expect(abs(face.looking(at: target).compensatedBlendShape.eyeBlinkLeft - blink) < 1e-4)
    }

    @Test
    func lookingTheSameWayChangesNothing() {
        var shape = Self.arKitShape(lookAtPoint: SIMD2(0.2, -0.5), blink: 0.3)
        (shape.eyeLookUpLeft, shape.eyeLookInRight) = (0.1, 0.2)
        let face = Self.face(shape)
        #expect(face.looking(at: shape.lookAtPoint) == face)
    }

    /// A blink ARKit reported on an iPhone at 60 fps: the eyes dip on the way down and again on the way up
    @Test
    func aBlinkOfARKitBarelyMovesTheGaze() {
        let blink: [(blink: Float, lookAtY: Float)] = [
            (0, -0.50), (0, -0.48), (0.02, -0.59), (0.34, -1.18), (0.79, -0.95), (0.93, -0.54), (0.93, -0.36),
            (0.82, -0.79), (0.38, -1.10), (0.09, -0.89), (0, -0.71), (0, -0.62), (0, -0.56), (0, -0.58),
        ]
        func swing(_ values: [Float]) -> Float { values.max()! - values.min()! }
        var hold = BlinkGazeHold()
        let held = blink.enumerated().map { index, frame in
            hold.filter(Self.face(Self.arKitShape(lookAtPoint: SIMD2(0, frame.lookAtY), blink: frame.blink)),
                        time: Double(index) / 60).blendShape
        }
        #expect(swing(held.map(\.lookAtPoint.y)) < 0.25 * swing(blink.map(\.lookAtY)))
        // The shapes a Perfect Sync model's eyes follow are held along with it
        #expect(held.allSatisfy { abs($0.eyeLookDownLeft + $0.lookAtPoint.y * GazeScale.vcamMotion.down) < 1e-4 })
    }

    /// iFacialMocap relays the eye angles next to the shapes ARKit gave them, which pins the scale to ARKit's own
    @Test
    func theScaleMatchesTheShapesARKitGivesTheSameAngle() {
        // Both eyes 6.03 degrees down, with eyeLookDown at 0.17
        let scale = GazeScale(eyeAngleRange: SIMD2(19, 13) * .pi / 180)
        #expect(abs(scale.shapeWeights(of: SIMD2(0, -6.03 / 13)).y + 0.17) < 0.01)
    }
}
