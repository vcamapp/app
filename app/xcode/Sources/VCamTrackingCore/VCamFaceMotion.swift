import SIMDCompat
import VCamEntity
import VCamMotionV1

/// A face sample in the VCamMotion convention: the head pose is the subject's own
/// while the sided shapes and the gaze are named through the mirror, as ARKit reports them.
public struct VCamFaceMotion: Equatable, Sendable {
    public var head: VCamMotion.Head
    public var blendShape: BlendShape
    /// The scale of `blendShape.lookAtPoint`
    public var gazeScale: GazeScale

    public init(head: VCamMotion.Head, blendShape: BlendShape, gazeScale: GazeScale) {
        self.head = head
        self.blendShape = blendShape
        self.gazeScale = gazeScale
    }

    /// Mirroring the sided shapes and the gaze back yields the builders' anatomical input
    public var anatomicalBlendShape: BlendShape {
        blendShape.horizontallyMirrored()
    }

    /// The same face looking at `lookAtPoint`, with the eye-look shapes and the lids following the gaze
    public func looking(at lookAtPoint: SIMD2<Float>) -> VCamFaceMotion {
        var face = self
        // The lids follow their own eye on anatomical values
        face.blendShape = FaceTransformValues.looking(
            at: SIMD2(-lookAtPoint.x, lookAtPoint.y), anatomicalBlendShape, gazeScale: gazeScale
        ).horizontallyMirrored()
        return face
    }

    /// The shapes `perfectSync` lays out, for senders that forward them by name
    public var compensatedBlendShape: BlendShape {
        FaceTransformValues.compensated(anatomicalBlendShape)
    }

    /// With the subject's own sides; `FacePresentation` presents it
    public func vcamHeadTransform(useEyeTracking: Bool, useVowelEstimation: Bool) -> [Float] {
        FaceTransformValues.vcamHeadTransform(
            translation: head.translation,
            rotationEuler: head.rotation.eulerAngles(),
            blendShape: anatomicalBlendShape,
            gazeScale: gazeScale,
            useEyeTracking: useEyeTracking,
            vowel: useVowelEstimation ? VowelEstimator.estimate(blendShape: blendShape) : .a
        )
    }

    /// With the subject's own sides; `FacePresentation` presents it
    public func perfectSync(useEyeTracking: Bool) -> [Float] {
        FaceTransformValues.perfectSync(
            translation: head.translation,
            rotationEuler: head.rotation.eulerAngles(),
            blendShape: anatomicalBlendShape,
            useEyeTracking: useEyeTracking
        )
    }
}

public extension VCamMotion {
    var face: VCamFaceMotion {
        VCamFaceMotion(head: head, blendShape: blendShape, gazeScale: .vcamMotion)
    }
}
