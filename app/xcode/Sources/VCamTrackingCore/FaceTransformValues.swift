import SIMDCompat
import VCamEntity
import VCamMotionV1

/// Builds the face arrays with the subject's own anatomical sides for the head pose, the sided
/// shapes and the gaze alike (see `VCamFaceMotion.anatomicalBlendShape`). `FacePresentation` mirrors
/// them once, right before they leave for the avatar.
///
/// Mirroring flips all of those channels together: flipping only some would make a wink
/// close the eye on the opposite side of the screen from the head turn.
package enum FaceTransformValues {
    /// Positions in `TrackingMappingEntry.trackingValueKeys(for: .blendShape)` order
    private enum LegacyIndex {
        static let posX = 0
        static let yaw = 4
        static let roll = 5
        static let blinkLeft = 6
        static let blinkRight = 7
        static let eyeX = 9
        /// What turns the other way when the face is seen from the other side
        static let horizontal = [posX, yaw, roll, eyeX]
    }

    /// Positions in `TrackingMappingEntry.trackingValueKeys(for: .perfectSync)` order
    private enum PerfectSyncIndex {
        static let posX = 0
        static let yaw = 4
        static let roll = 5
        static let gazeX = 6
        /// The shapes follow in `BlendShape.wireOrder`
        static let firstShape = 8
    }

    package static func vcamHeadTransform(translation: SIMD3<Float>, rotationEuler: SIMD3<Float>,
                                          blendShape: BlendShape, useEyeTracking: Bool, vowel: Vowel) -> [Float] {
        let blendShape = compensated(blendShape)
        let gaze = gaze(of: blendShape, useEyeTracking: useEyeTracking)
        var values = headPoseValues(translation: translation, rotationEuler: rotationEuler)
        values += [
            blendShape.eyeBlinkLeft,
            blendShape.eyeBlinkRight,
            blendShape.jawOpen,
            gaze.x,
            gaze.y,
            Float(vowel.rawValue)
        ]
        return values
    }

    package static func perfectSync(translation: SIMD3<Float>, rotationEuler: SIMD3<Float>,
                                    blendShape: BlendShape, useEyeTracking: Bool) -> [Float] {
        let blendShape = compensated(blendShape)
        let gaze = gaze(of: blendShape, useEyeTracking: useEyeTracking)
        var values = headPoseValues(translation: translation, rotationEuler: rotationEuler)
        values += [gaze.x, gaze.y]
        blendShape.appendWireOrderValues(to: &values, useEyeTracking: useEyeTracking)
        return values
    }

    /// Both modes take the gaze from `lookAtPoint` rather than the gaze shapes: corrections made upstream
    /// (holding the gaze through a blink, recentring, the tracking weights) apply to `lookAtPoint` only.
    /// It drives the eyes through its own channel, so it is gated with the eye block
    private static func gaze(of blendShape: BlendShape, useEyeTracking: Bool) -> SIMD2<Float> {
        useEyeTracking ? blendShape.lookAtPoint : .zero
    }

    private static func headPoseValues(translation: SIMD3<Float>, rotationEuler: SIMD3<Float>) -> [Float] {
        [translation.x, translation.y, translation.z, rotationEuler.x, rotationEuler.y, rotationEuler.z]
    }

    /// The shapes the builders pass on. The blink compensation runs on anatomical values,
    /// so each blink pairs with its own eye's downward gaze regardless of the presentation.
    package static func compensated(_ blendShape: BlendShape) -> BlendShape {
        blendShape.compensatingBlinkForDownwardGaze()
    }

    /// The Vision camera path builds its array in image space, so its head components and
    /// pupil-based gaze come mirrored while its blinks are anatomical: Vision names
    /// its landmarks after the subject's own sides.
    package static func anatomical(imageSpaceValues: [Float]) -> [Float] {
        var values = imageSpaceValues
        for index in LegacyIndex.horizontal {
            values[index].negate()
        }
        return values
    }

    /// The mirrored presentation of an array the builders made: the same flip as `BlendShape.horizontallyMirrored()`
    /// together with the head turning the other way
    package static func mirrored(_ values: [Float], mode: TrackingMode) -> [Float] {
        var values = values
        switch mode {
        case .blendShape:
            for index in LegacyIndex.horizontal {
                values[index].negate()
            }
            values.swapAt(LegacyIndex.blinkLeft, LegacyIndex.blinkRight)
        case .perfectSync:
            for index in [PerfectSyncIndex.posX, PerfectSyncIndex.yaw, PerfectSyncIndex.roll, PerfectSyncIndex.gazeX] {
                values[index].negate()
            }
            for (left, right) in BlendShape.horizontallyMirroredWirePairs {
                values.swapAt(PerfectSyncIndex.firstShape + left, PerfectSyncIndex.firstShape + right)
            }
        }
        return values
    }
}

private extension BlendShape {
    /// ARKit-style trackers raise eyeBlink as the lids follow a downward gaze,
    /// leaving the avatar half-asleep whenever it looks down. Cancel that share
    /// of the blink, rescaled so an intentional blink still reaches 1.
    func compensatingBlinkForDownwardGaze() -> BlendShape {
        var compensated = self
        compensated.eyeBlinkLeft = Self.cancelingLidFollow(blink: eyeBlinkLeft, lookDown: eyeLookDownLeft)
        compensated.eyeBlinkRight = Self.cancelingLidFollow(blink: eyeBlinkRight, lookDown: eyeLookDownRight)
        return compensated
    }

    private static func cancelingLidFollow(blink: Float, lookDown: Float) -> Float {
        let lidFollow = 0.5 * simd_clamp(lookDown, 0, 1)
        return simd_clamp((blink - lidFollow) / (1 - lidFollow), 0, 1)
    }
}
