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

    /// The default mappings of `_eyeX` and `_eyeY` take the weights of the eye-look shapes, so the gaze is
    /// converted to them
    package static func vcamHeadTransform(translation: SIMD3<Float>, rotationEuler: SIMD3<Float>,
                                          blendShape: BlendShape, gazeScale: GazeScale, useEyeTracking: Bool,
                                          vowel: Vowel) -> [Float] {
        let blendShape = compensated(blendShape)
        return legacyValues(
            translation: translation, rotationEuler: rotationEuler,
            blinkLeft: blendShape.eyeBlinkLeft, blinkRight: blendShape.eyeBlinkRight, mouthOpen: blendShape.jawOpen,
            gaze: gazeScale.shapeWeights(of: gaze(of: blendShape, useEyeTracking: useEyeTracking)), vowel: vowel,
            smile: (blendShape.mouthSmileLeft + blendShape.mouthSmileRight) / 2
        )
    }

    /// Lays the values out in `TrackingMappingEntry.trackingValueKeys(for: .blendShape)` order
    package static func legacyValues(translation: SIMD3<Float>, rotationEuler: SIMD3<Float>,
                                     blinkLeft: Float, blinkRight: Float, mouthOpen: Float,
                                     gaze: SIMD2<Float>, vowel: Vowel, smile: Float) -> [Float] {
        var values = headPoseValues(translation: translation, rotationEuler: rotationEuler)
        values += [blinkLeft, blinkRight, mouthOpen, gaze.x, gaze.y, Float(vowel.rawValue), smile]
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

    /// Both modes take the gaze from `lookAtPoint` rather than the gaze shapes: its tracking weights apply to
    /// `lookAtPoint` only. It drives the eyes through its own channel, so it is gated with the eye block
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

    /// Turns both eyes by the change of `lookAtPoint`, each from where its own shapes have it. The lids follow a
    /// gaze down, so the share of the blink that comes from it moves along, and `compensated` still leaves the
    /// blink the person made.
    package static func looking(at lookAtPoint: SIMD2<Float>, _ blendShape: BlendShape, gazeScale: GazeScale) -> BlendShape {
        let turn = lookAtPoint - blendShape.lookAtPoint
        guard turn != .zero else { return blendShape }
        let blink = compensated(blendShape)
        var turned = blendShape
        turned.lookAtPoint = lookAtPoint
        turned.turnEye(right: \.eyeLookInLeft, left: \.eyeLookOutLeft, up: \.eyeLookUpLeft, down: \.eyeLookDownLeft,
                       by: turn, scale: gazeScale)
        turned.turnEye(right: \.eyeLookOutRight, left: \.eyeLookInRight, up: \.eyeLookUpRight, down: \.eyeLookDownRight,
                       by: turn, scale: gazeScale)
        turned.eyeBlinkLeft = BlendShape.addingLidFollow(blink: blink.eyeBlinkLeft, lookDown: turned.eyeLookDownLeft)
        turned.eyeBlinkRight = BlendShape.addingLidFollow(blink: blink.eyeBlinkRight, lookDown: turned.eyeLookDownRight)
        return turned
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

    static func cancelingLidFollow(blink: Float, lookDown: Float) -> Float {
        let lidFollow = lidFollow(lookDown: lookDown)
        return simd_clamp((blink - lidFollow) / (1 - lidFollow), 0, 1)
    }

    /// The inverse of `cancelingLidFollow`
    static func addingLidFollow(blink: Float, lookDown: Float) -> Float {
        let lidFollow = lidFollow(lookDown: lookDown)
        return blink * (1 - lidFollow) + lidFollow
    }

    private static func lidFollow(lookDown: Float) -> Float {
        0.5 * simd_clamp(lookDown, 0, 1)
    }

    /// `right` and `left` are the shapes that turn the eye toward positive and negative `lookAtPoint.x`
    mutating func turnEye(right: WritableKeyPath<BlendShape, Float>, left: WritableKeyPath<BlendShape, Float>,
                          up: WritableKeyPath<BlendShape, Float>, down: WritableKeyPath<BlendShape, Float>,
                          by turn: SIMD2<Float>, scale: GazeScale) {
        let gaze = scale.lookAtPoint(ofShapeWeights: SIMD2(
            self[keyPath: right] - self[keyPath: left], self[keyPath: up] - self[keyPath: down]))
        let weights = scale.shapeWeights(of: gaze + turn)
        setOpposing(right, left, difference: weights.x)
        setOpposing(up, down, difference: weights.y)
    }

    /// Trackers that score each shape on its own raise both sides of a pair a little, which stays as it is
    private mutating func setOpposing(_ positive: WritableKeyPath<BlendShape, Float>,
                                      _ negative: WritableKeyPath<BlendShape, Float>, difference: Float) {
        let shared = min(self[keyPath: positive], self[keyPath: negative])
        self[keyPath: positive] = simd_clamp(shared + max(difference, 0), 0, 1)
        self[keyPath: negative] = simd_clamp(shared + max(-difference, 0), 0, 1)
    }
}
