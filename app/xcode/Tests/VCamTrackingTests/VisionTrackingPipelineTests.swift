import CoreMedia
import CoreVideo
import Synchronization
import Testing
import VCamCamera
@testable import VCamTracking
@testable import VCamTrackingCore

@Suite
struct VisionTrackingPipelineTests {
    @Test
    func configurationNeedsFaceLandmarksForFaceTrackingOrEmotion() {
        #expect(makeConfiguration(usage: .faceTracking).needsFaceLandmarks)
        #expect(makeConfiguration(usage: .disabled, isEmotionEnabled: true).needsFaceLandmarks)
        #expect(!makeConfiguration(usage: .handTracking).needsFaceLandmarks)
    }

    @Test
    func configurationNeedsHandPoseForHandOrFingerTracking() {
        #expect(makeConfiguration(usage: .handTracking).needsHandPose)
        #expect(makeConfiguration(usage: .fingerTracking).needsHandPose)
        #expect(makeConfiguration(usage: [.handTracking, .fingerTracking]).needsHandPose)
        #expect(!makeConfiguration(usage: .faceTracking).needsHandPose)
    }

    @Test
    func configurationUsesAlternativeHandMapperOnlyForHandOutput() {
        var handConfiguration = makeConfiguration(usage: .handTracking)
        handConfiguration.usesAlternativeHandMapper = true
        #expect(handConfiguration.shouldUseAlternativeHandMapper)

        var fingerConfiguration = makeConfiguration(usage: .fingerTracking)
        fingerConfiguration.usesAlternativeHandMapper = true
        #expect(!fingerConfiguration.shouldUseAlternativeHandMapper)

        var disabledConfiguration = makeConfiguration(usage: .handTracking)
        disabledConfiguration.usesAlternativeHandMapper = false
        #expect(!disabledConfiguration.shouldUseAlternativeHandMapper)
    }

    @Test
    func alternativeHandMapperRequiresFaceLandmarksForItsFaceAnchor() {
        var configuration = makeConfiguration(usage: .handTracking)
        configuration.usesAlternativeHandMapper = true
        #expect(configuration.needsFaceLandmarks)
        #expect(!makeConfiguration(usage: .handTracking).needsFaceLandmarks)
    }

    @Test
    func faceLandmarksOnlyAnchorHandsWhenNothingReadsTheFace() {
        var configuration = makeConfiguration(usage: .handTracking)
        configuration.usesAlternativeHandMapper = true
        #expect(configuration.needsFaceLandmarksOnlyForHandAnchor)

        var faceConfiguration = makeConfiguration(usage: [.faceTracking, .handTracking])
        faceConfiguration.usesAlternativeHandMapper = true
        #expect(!faceConfiguration.needsFaceLandmarksOnlyForHandAnchor)

        var emotionConfiguration = makeConfiguration(usage: .handTracking, isEmotionEnabled: true)
        emotionConfiguration.usesAlternativeHandMapper = true
        #expect(!emotionConfiguration.needsFaceLandmarksOnlyForHandAnchor)

        #expect(!makeConfiguration(usage: .handTracking).needsFaceLandmarksOnlyForHandAnchor)
    }

    @Test
    func handAnchorRefreshesOnTheFirstFrameAndThenAtItsInterval() {
        var cadence = HandAnchorCadence()
        let refreshes = (0..<7).map { _ in cadence.refreshesAnchor() }
        #expect(refreshes == (0..<7).map { $0 % HandAnchorCadence.framesBetweenRefreshes == 0 })
    }

    @Test
    func captureUsesBGRAOnlyWhileAlternativeHandMapperIsActive() {
        var configuration = makeConfiguration(usage: .handTracking)
        configuration.usesAlternativeHandMapper = true
        #expect(configuration.capturePixelFormat == kCVPixelFormatType_32BGRA)

        #expect(makeConfiguration(usage: .handTracking).capturePixelFormat == CameraSession.defaultPixelFormat)

        // Vision-only finger tracking must not pay for the BGRA conversion
        var fingerConfiguration = makeConfiguration(usage: .fingerTracking)
        fingerConfiguration.usesAlternativeHandMapper = true
        #expect(fingerConfiguration.capturePixelFormat == CameraSession.defaultPixelFormat)
    }

    @Test
    func configurationUsesAlternativeFaceProviderOnlyForFaceOutput() {
        var faceConfiguration = makeConfiguration(usage: .faceTracking)
        faceConfiguration.usesAlternativeFaceProvider = true
        #expect(faceConfiguration.shouldUseAlternativeFaceProvider)

        var handConfiguration = makeConfiguration(usage: .handTracking)
        handConfiguration.usesAlternativeFaceProvider = true
        #expect(!handConfiguration.shouldUseAlternativeFaceProvider)
    }

    @Test
    func alternativeFaceProviderReplacesVisionLandmarksButStillProcessesFrames() {
        var configuration = makeConfiguration(usage: .faceTracking)
        configuration.usesAlternativeFaceProvider = true
        // The provider replaces the Vision face path, so its landmarks are skipped,
        #expect(!configuration.needsFaceLandmarks)
        // but frames must still be delivered for the provider to run.
        #expect(configuration.needsVisionProcessing)
        // The provider consumes the biplanar capture format, unlike the hand backend
        #expect(configuration.capturePixelFormat == CameraSession.defaultPixelFormat)
    }

    @Test
    func alternativeFaceProviderKeepsBiplanarCaptureEvenWithTheAlternativeHandMapper() {
        var configuration = makeConfiguration(usage: [.faceTracking, .handTracking])
        configuration.usesAlternativeHandMapper = true
        configuration.usesAlternativeFaceProvider = true
        // The face backend cannot consume BGRA, so it decides the capture format
        // and the hand backend converts each frame instead.
        #expect(configuration.capturePixelFormat == CameraSession.defaultPixelFormat)
    }

    @Test
    func configurationBuildsFaceGeometryOnlyForFaceOutputOrAlternativeHandAnchor() {
        #expect(makeConfiguration(usage: .faceTracking).needsFaceGeometry)
        #expect(!makeConfiguration(usage: .disabled, isEmotionEnabled: true).needsFaceGeometry)

        var configuration = makeConfiguration(usage: .handTracking)
        configuration.usesAlternativeHandMapper = true
        #expect(configuration.needsFaceGeometry)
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
        (usage: AvatarWebCamera.Usage.faceTracking, isEmotionEnabled: false, needsCameraCapture: true),
        (usage: .handTracking, isEmotionEnabled: false, needsCameraCapture: true),
        (usage: .fingerTracking, isEmotionEnabled: false, needsCameraCapture: true),
        // Emotion alone is covered by the mic, so it must not turn the camera on
        (usage: .disabled, isEmotionEnabled: true, needsCameraCapture: false),
        (usage: .disabled, isEmotionEnabled: false, needsCameraCapture: false),
    ])
    func configurationNeedsCameraCaptureForCameraDrivenTracking(
        pattern: (usage: AvatarWebCamera.Usage, isEmotionEnabled: Bool, needsCameraCapture: Bool)
    ) {
        let configuration = makeConfiguration(usage: pattern.usage, isEmotionEnabled: pattern.isEmotionEnabled)
        #expect(configuration.needsCameraCapture == pattern.needsCameraCapture)
    }

    @Test
    func configurationDoesNotNeedCameraCaptureForDisabledFingerTracking() {
        let configuration = VisionTrackingConfigurationSnapshot(
            revision: 0,
            usage: .fingerTracking,
            isEmotionEnabled: false,
            finger: .init(open: 1, close: 1, isFingerEnabled: false)
        )

        #expect(!configuration.needsCameraCapture)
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

    private func makeConfiguration(usage: AvatarWebCamera.Usage, isEmotionEnabled: Bool = false) -> VisionTrackingConfigurationSnapshot {
        VisionTrackingConfigurationSnapshot(
            revision: 0,
            usage: usage,
            isEmotionEnabled: isEmotionEnabled,
            finger: .init(open: 1, close: 1, isFingerEnabled: true)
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
