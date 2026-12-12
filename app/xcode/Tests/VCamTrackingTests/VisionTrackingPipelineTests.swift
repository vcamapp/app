import CoreMedia
import Synchronization
import Testing
@testable import VCamTracking
@testable import VCamTrackingCore

@Suite
struct VisionTrackingPipelineTests {
    @Test(arguments: [
        (configuration(usage: .faceTracking), true),
        (configuration(usage: .disabled, isEmotionEnabled: true), true),
        (configuration(usage: .handTracking), false),
    ])
    func configurationNeedsFaceLandmarksForFaceTrackingOrEmotion(
        configuration: VisionTrackingConfigurationSnapshot, needsFaceLandmarks: Bool
    ) {
        #expect(configuration.needsFaceLandmarks == needsFaceLandmarks)
    }

    @Test(arguments: [
        (configuration(usage: .handTracking), true),
        (configuration(usage: .fingerTracking), true),
        (configuration(usage: [.handTracking, .fingerTracking]), true),
        (configuration(usage: .faceTracking), false),
    ])
    func configurationNeedsHandPoseForHandOrFingerTracking(
        configuration: VisionTrackingConfigurationSnapshot, needsHandPose: Bool
    ) {
        #expect(configuration.needsHandPose == needsHandPose)
    }

    @Test(arguments: [
        (configuration(usage: .handTracking, usesAlternativeHandMapper: true), true),
        (configuration(usage: .fingerTracking, usesAlternativeHandMapper: true), false),
        (configuration(usage: .handTracking), false),
    ])
    func configurationUsesAlternativeHandMapperOnlyForHandOutput(
        configuration: VisionTrackingConfigurationSnapshot, shouldUseAlternativeHandMapper: Bool
    ) {
        #expect(configuration.shouldUseAlternativeHandMapper == shouldUseAlternativeHandMapper)
    }

    @Test
    func alternativeHandMapperRequiresFaceLandmarksForItsFaceAnchor() {
        #expect(Self.configuration(usage: .handTracking, usesAlternativeHandMapper: true).needsFaceLandmarks)
    }

    @Test
    func faceLandmarksOnlyAnchorHandsWhenNothingReadsTheFace() {
        #expect(Self.configuration(usage: .handTracking, usesAlternativeHandMapper: true).needsFaceLandmarksOnlyForHandAnchor)
        #expect(!Self.configuration(usage: [.faceTracking, .handTracking], usesAlternativeHandMapper: true).needsFaceLandmarksOnlyForHandAnchor)
        #expect(!Self.configuration(usage: .handTracking, isEmotionEnabled: true, usesAlternativeHandMapper: true).needsFaceLandmarksOnlyForHandAnchor)
        #expect(!Self.configuration(usage: .handTracking).needsFaceLandmarksOnlyForHandAnchor)
    }

    @Test
    func handAnchorRefreshesOnTheFirstFrameAndThenAtItsInterval() {
        var cadence = HandAnchorCadence()
        let refreshes = (0..<7).map { _ in cadence.refreshesAnchor() }
        #expect(refreshes == (0..<7).map { $0 % HandAnchorCadence.framesBetweenRefreshes == 0 })
    }

    @Test
    func configurationUsesAlternativeFaceProviderOnlyForFaceOutput() {
        #expect(Self.configuration(usage: .faceTracking, usesAlternativeFaceProvider: true).shouldUseAlternativeFaceProvider)
        #expect(!Self.configuration(usage: .handTracking, usesAlternativeFaceProvider: true).shouldUseAlternativeFaceProvider)
    }

    @Test
    func alternativeFaceProviderReplacesVisionLandmarksButStillProcessesFrames() {
        let configuration = Self.configuration(usage: .faceTracking, usesAlternativeFaceProvider: true)
        // The provider replaces the Vision face path, so its landmarks are skipped,
        #expect(!configuration.needsFaceLandmarks)
        // but frames must still be delivered for the provider to run.
        #expect(configuration.needsVisionProcessing)
    }

    @Test(arguments: [
        (configuration(usage: .faceTracking), true),
        (configuration(usage: .disabled, isEmotionEnabled: true), false),
        (configuration(usage: .handTracking, usesAlternativeHandMapper: true), true),
    ])
    func configurationBuildsFaceGeometryOnlyForFaceOutputOrAlternativeHandAnchor(
        configuration: VisionTrackingConfigurationSnapshot, needsFaceGeometry: Bool
    ) {
        #expect(configuration.needsFaceGeometry == needsFaceGeometry)
    }

    @Test
    func trackingOutputReportsWhetherItContainsValues() {
        #expect(TrackingOutput(face: nil, hands: nil, emotion: nil).isEmpty)
        #expect(!TrackingOutput(face: .vcamBlendShape([]), hands: nil, emotion: nil).isEmpty)
        #expect(!TrackingOutput(
            face: nil,
            hands: .init(handsValues: [], fingersValues: nil),
            emotion: nil
        ).isEmpty)
        #expect(!TrackingOutput(face: nil, hands: nil, emotion: .neutral).isEmpty)
    }

    @Test(arguments: [
        (configuration(usage: .faceTracking), true),
        (configuration(usage: .handTracking), true),
        (configuration(usage: .fingerTracking), true),
        (configuration(usage: .fingerTracking, isFingerEnabled: false), false),
        // Emotion alone is covered by the mic, so it must not turn the camera on
        (configuration(usage: .disabled, isEmotionEnabled: true), false),
        (configuration(usage: .disabled), false),
    ])
    func configurationNeedsCameraCaptureForCameraDrivenTracking(
        configuration: VisionTrackingConfigurationSnapshot, needsCameraCapture: Bool
    ) {
        #expect(configuration.needsCameraCapture == needsCameraCapture)
    }

    @Test
    func handSmoothingStateReturnsRequestedOutputsOnly() {
        var smoothing = HandSmoothingState()
        let output = smoothing.makeOutput(
            hands: makeHands(),
            needsHandOutput: true,
            needsFingerOutput: false
        )

        #expect(output.handsValues?.count == 12)
        #expect(output.fingersValues == nil)
    }

    @Test
    func handSmoothingStateResetsMissingHandPosition() {
        var smoothing = HandSmoothingState()

        _ = smoothing.makeOutput(
            hands: makeHands(left: Self.makeHand(wrist: .init(0.4, 0.5)), right: nil),
            needsHandOutput: true,
            needsFingerOutput: false
        )

        let missingOutput = smoothing.makeOutput(
            hands: makeHands(left: nil, right: nil),
            needsHandOutput: true,
            needsFingerOutput: true
        )

        #expect(missingOutput.handsValues?[0] == -1)
        #expect(missingOutput.handsValues?[1] == -1)
        #expect(missingOutput.fingersValues?.count == 10)
    }

    /// Building a backend can load private frameworks and models, so a user who turned
    /// one off must not pay for it when the camera starts.
    @Test
    func alternativeBackendsAreNotBuiltWhenThePipelineIsCreated() {
        let builds = Mutex(0)

        _ = VisionTrackingPipeline(
            frameStream: VisionFrameStream(),
            handPoseMapperFactory: { builds.withLock { $0 += 1 }; return MockHandPoseMapper() },
            faceTrackingProviderFactory: { builds.withLock { $0 += 1 }; return MockFaceTrackingProvider() }
        ) { _ in }

        #expect(builds.withLock { $0 } == 0)
    }

    private static func configuration(
        usage: AvatarWebCamera.Usage,
        isEmotionEnabled: Bool = false,
        isFingerEnabled: Bool = true,
        usesAlternativeHandMapper: Bool = false,
        usesAlternativeFaceProvider: Bool = false
    ) -> VisionTrackingConfigurationSnapshot {
        VisionTrackingConfigurationSnapshot(
            revision: 0,
            usage: usage,
            isEmotionEnabled: isEmotionEnabled,
            finger: .init(open: 1, close: 1, isFingerEnabled: isFingerEnabled),
            usesAlternativeHandMapper: usesAlternativeHandMapper,
            usesAlternativeFaceProvider: usesAlternativeFaceProvider
        )
    }

    private func makeHands(
        left: VCamHands.Hand? = makeHand(wrist: .init(0.1, 0.2)),
        right: VCamHands.Hand? = makeHand(wrist: .init(-0.1, 0.2))
    ) -> VCamHands {
        VCamHands(left: left, right: right)
    }

    private static func makeHand(wrist: SIMD2<Float>) -> VCamHands.Hand {
        VCamHands.Hand(
            wrist: wrist,
            thumbCMC: wrist + .init(0.1, 0.1),
            littleMCP: wrist + .init(-0.1, 0.1),
            thumbTip: 0.2,
            indexTip: 0.3,
            middleTip: 0.4,
            ringTip: 0.5,
            littleTip: 0.6
        )
    }
}

private final class MockHandPoseMapper: HandPoseMapper {
    func map(sampleBuffer: CMSampleBuffer, face: HandPoseFaceContext?, fingersEnabled: Bool) {}
}

private final class MockFaceTrackingProvider: FaceTrackingProvider {
    func process(sampleBuffer: CMSampleBuffer, captureSize: CGSize) -> CameraFaceTrackingResult? { nil }
    func calibrate() {}
}
