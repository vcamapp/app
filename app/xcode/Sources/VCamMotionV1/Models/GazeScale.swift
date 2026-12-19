import SIMDCompat

/// How `BlendShape.lookAtPoint` relates to the eye-look shapes: the shape weight one unit of it stands for.
/// Trackers that measure the eyes' angle reach ±1 at their own range, far inside the one the shapes cover
public struct GazeScale: Equatable, Sendable {
    /// `eyeLookIn` / `eyeLookOut`
    public let horizontal: Float
    /// `eyeLookUp`
    public let up: Float
    /// `eyeLookDown`
    public let down: Float

    /// `lookAtPoint` is the difference of the shapes themselves
    public static let shapes = Self(horizontal: 1, up: 1, down: 1)
    /// The face of a `VCamMotion`, which is tracked with ARKit
    public static let vcamMotion = Self(eyeAngleRange: vcamMotionEyeAngleRange)
    /// The horizontal and vertical eye angles, in radians, where the `lookAtPoint` of a `VCamMotion` reaches 1
    public static let vcamMotionEyeAngleRange = SIMD2<Float>(0.4, 0.15)

    /// The eye angles where ARKit's shapes reach 1. The shapes are exactly proportional to the angle
    private enum ARKitShapeRange {
        static let horizontal: Float = 35 * .pi / 180
        static let up: Float = 25 * .pi / 180
        static let down: Float = 35 * .pi / 180
    }

    private init(horizontal: Float, up: Float, down: Float) {
        self.horizontal = horizontal
        self.up = up
        self.down = down
    }

    /// `lookAtPoint` is ARKit's eye angle over `eyeAngleRange`, the horizontal and vertical angles in radians where it reaches 1
    public init(eyeAngleRange: SIMD2<Float>) {
        self.init(
            horizontal: eyeAngleRange.x / ARKitShapeRange.horizontal,
            up: eyeAngleRange.y / ARKitShapeRange.up,
            down: eyeAngleRange.y / ARKitShapeRange.down
        )
    }

    /// A `lookAtPoint` in the weights of the shapes, positive toward the same side
    public func shapeWeights(of lookAtPoint: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(lookAtPoint.x * horizontal, lookAtPoint.y * (lookAtPoint.y < 0 ? down : up))
    }

    /// The `lookAtPoint` that has these weights
    public func lookAtPoint(ofShapeWeights weights: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(weights.x / horizontal, weights.y / (weights.y < 0 ? down : up))
    }
}
