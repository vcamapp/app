#if canImport(Darwin)
import Vision

public protocol HeadPoseEstimator {
    func configure(size: CGSize)
    func calibrate()
    func estimate(_ landmarks: VisionLandmarks, observation: FaceObservation) -> (position: SIMD3<Float>, rotation: SIMD3<Float>)
}

public enum VisionHeadPoseEstimator {
    nonisolated(unsafe) public static var create: () -> any HeadPoseEstimator = {
        EmptyHeadPoseEstimator()
    }
}

private final class EmptyHeadPoseEstimator: HeadPoseEstimator {
    func configure(size: CGSize) {}
    func calibrate() {}
    func estimate(_ landmarks: VisionLandmarks, observation: FaceObservation) -> (position: SIMD3<Float>, rotation: SIMD3<Float>) {
        (.zero, .zero)
    }
}
#endif
