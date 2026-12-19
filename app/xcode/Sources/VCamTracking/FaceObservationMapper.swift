import simd
import Vision
import VCamTrackingCore
import VCamEntity

struct FaceObservationMapper {
    /// `VisionLandmarks` reads `allPoints` by index in the 76-point layout of revision 3.
    /// Revision 4 (the default from macOS 27) has 98 points in another order, which breaks
    /// blink and mouth estimation while head pose still looks fine.
    private let request = DetectFaceLandmarksRequest(.revision3)

    /// Reusing the previous observation via `inputFaceObservations` skips the costly
    /// full-frame face detector. Landmarks are still recomputed on reused frames, but
    /// roll/yaw/pitch/boundingBox are copied from the input unchanged, so head pose
    /// updates only on full detections. Alternating keeps that staleness to one frame.
    private static let framesBetweenFullDetections = 2
    private var reusableObservation: FaceObservation?
    private var framesSinceFullDetection = 0
    private var lastRequestWasFullDetection = true

    /// Kept for hand backends that anchor hand positions to the face
    private(set) var latestFace: HandPoseFaceContext?

    private var expressionCounter = 0
    private var poseEstimator: any HeadPoseEstimator
    private var facialEstimator: FacialEstimator
    private var facialExpressionEstimator: FacialExpressionEstimator

    init(
        poseEstimator: any HeadPoseEstimator = VisionHeadPoseEstimator.create(),
        facialEstimator: FacialEstimator = .create(),
        facialExpressionEstimator: FacialExpressionEstimator = .create()
    ) {
        self.poseEstimator = poseEstimator
        self.facialEstimator = facialEstimator
        self.facialExpressionEstimator = facialExpressionEstimator
    }

    mutating func configure(size: CGSize) {
        poseEstimator.configure(size: size)
    }

    mutating func nextRequest() -> DetectFaceLandmarksRequest {
        var request = self.request
        if let reusableObservation, framesSinceFullDetection < Self.framesBetweenFullDetections - 1 {
            framesSinceFullDetection += 1
            lastRequestWasFullDetection = false
            request.inputFaceObservations = [reusableObservation]
        } else {
            framesSinceFullDetection = 0
            lastRequestWasFullDetection = true
        }
        return request
    }

    mutating func noteObservations(_ observations: [FaceObservation]) {
        guard observations.contains(where: { $0.landmarks != nil }) else {
            // Once the face is lost, reused input would pin the search to the
            // stale box; fall back to full detections until it is found again
            reusableObservation = nil
            return
        }
        if lastRequestWasFullDetection {
            reusableObservation = observations.first { $0.landmarks != nil }
        }
    }

    mutating func calibrate() {
        poseEstimator.calibrate()
    }

    func previousRawEyeballY() -> Float {
        facialEstimator.prevRawEyeballY()
    }

    mutating func map(
        observations: [FaceObservation],
        captureSize: CGSize,
        configuration: VisionTrackingConfigurationSnapshot
    ) -> FaceTrackingOutput? {
        guard let observation = observations.first,
              let landmarks = observation.landmarks else {
            return nil
        }

        guard configuration.needsFaceGeometry else {
            return nil
        }

        let landmarks2D = VisionLandmarks(landmarks: landmarks, imageSize: captureSize)
        updateLatestFace(landmarks2D, captureSize: captureSize, observation: observation)
        guard configuration.shouldOutputFace else {
            return nil
        }
        let (headPosition, headRotation) = poseEstimator.estimate(landmarks2D, observation: observation)
        let facial = facialEstimator.estimate(landmarks2D)
        let values = [Float](
            arrayLiteral: headPosition.x, headPosition.y, headPosition.z,
            headRotation.x, headRotation.y, headRotation.z,
            facial.blendShapeLeftEye,
            facial.blendShapeRightEye,
            facial.blendShapeMouthOpen,
            facial.eyeball.x,
            facial.eyeball.y,
            Float(facial.vowel.rawValue),
            0 // The landmark estimator has no measure of a smile
        )
        return .vcamBlendShape(values)
    }

    /// The eye centers come from the eye corners in every configuration: the eye spacing sets the hand depth,
    /// and other contour points sit off the corners and widen it by about 30%.
    /// Reused observations copy yaw from the input unchanged, so it is at
    /// most one full detection stale. The head turns far slower than that.
    private mutating func updateLatestFace(
        _ landmarks: VisionLandmarks, captureSize: CGSize, observation: FaceObservation
    ) {
        let size = SIMD2(Float(captureSize.width), Float(captureSize.height))
        guard size.x > 0, size.y > 0 else { return }
        latestFace = HandPoseFaceContext(
            leftEyeCenter: (landmarks.leftEyeInner + landmarks.leftEyeOuter) / 2 / size,
            rightEyeCenter: (landmarks.rightEyeInner + landmarks.rightEyeOuter) / 2 / size,
            headYaw: Float(observation.yaw.converted(to: .radians).value)
        )
    }

    mutating func mapEmotionIfNeeded(
        observations: [FaceObservation],
        configuration: VisionTrackingConfigurationSnapshot
    ) -> FacialExpression? {
        guard configuration.isEmotionEnabled,
              let observation = observations.first,
              let landmarks = observation.landmarks else {
            return nil
        }

        defer { expressionCounter += 1 }
        guard expressionCounter > 4 else { return nil }

        expressionCounter = 0
        return facialExpressionEstimator.estimate(landmarks, observation)
    }
}
