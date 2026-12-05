import SIMDCompat
import VCamEntity
import VCamMotionV1

/// A face sample in the VCamMotion convention: the head pose is the subject's own
/// while the sided shapes and the gaze are named through the mirror, as ARKit reports them.
public struct VCamFaceMotion: Equatable, Sendable {
    public var head: VCamMotion.Head
    public var blendShape: BlendShape

    public init(head: VCamMotion.Head, blendShape: BlendShape) {
        self.head = head
        self.blendShape = blendShape
    }

    /// Mirroring the sided shapes and the gaze back yields the builders' anatomical input
    public var anatomicalBlendShape: BlendShape {
        blendShape.horizontallyMirrored()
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
        VCamFaceMotion(head: head, blendShape: blendShape)
    }
}
