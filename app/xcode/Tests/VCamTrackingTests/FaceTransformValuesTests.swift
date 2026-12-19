import Foundation
import simd
import Testing
import VCamEntity
import VCamMotionV1
@testable import VCamTrackingCore

@Suite
struct FaceTransformValuesTests {
    /// Indices of the Perfect Sync array, which the engine side maps by position.
    private enum Index {
        static let lookAtX = 6
        static let lookAtY = 7
        static let blendShapes = 8
    }

    private func index(of keyPath: WritableKeyPath<BlendShape, Float> & Sendable) -> Int {
        Index.blendShapes + BlendShape.wireOrder.firstIndex(of: keyPath)!
    }

    /// Built, then presented as the face reaches the avatar
    private func perfectSync(translation: SIMD3<Float>, rotationEuler: SIMD3<Float>, blendShape: BlendShape,
                             useEyeTracking: Bool, mirrored: Bool) -> [Float] {
        let values = FaceTransformValues.perfectSync(
            translation: translation, rotationEuler: rotationEuler, blendShape: blendShape, useEyeTracking: useEyeTracking)
        return FacePresentation.presenting(values, mode: .perfectSync, blinkSource: .both, mirrored: mirrored)
    }

    private func vcamHeadTransform(translation: SIMD3<Float>, rotationEuler: SIMD3<Float>, blendShape: BlendShape,
                                   gazeScale: GazeScale = .shapes, useEyeTracking: Bool, mirrored: Bool, vowel: Vowel) -> [Float] {
        let values = FaceTransformValues.vcamHeadTransform(
            translation: translation, rotationEuler: rotationEuler, blendShape: blendShape, gazeScale: gazeScale,
            useEyeTracking: useEyeTracking, vowel: vowel)
        return FacePresentation.presenting(values, mode: .blendShape, blinkSource: .both, mirrored: mirrored)
    }

    private func presenting(imageSpaceValues: [Float], mirrored: Bool) -> [Float] {
        FacePresentation.presenting(
            FaceTransformValues.anatomical(imageSpaceValues: imageSpaceValues), mode: .blendShape, blinkSource: .both,
            mirrored: mirrored)
    }

    private func makeBlendShape() -> BlendShape {
        var blend = BlendShape(lookAtPoint: .init(0.4, -0.6))
        blend.eyeBlinkLeft = 1
        blend.eyeLookInLeft = 0.7
        blend.jawOpen = 0.5
        return blend
    }

    /// The gaze reaches the avatar through its own channel rather than the wire order,
    /// so turning eye tracking off has to zero it as well as the eye block.
    @Test
    func disablingEyeTrackingZeroesTheGaze() {
        let values = perfectSync(
            translation: .zero, rotationEuler: .zero,
            blendShape: makeBlendShape(), useEyeTracking: false, mirrored: true
        )

        #expect(values[Index.lookAtX] == 0)
        #expect(values[Index.lookAtY] == 0)
    }

    /// The look at point and the gaze shapes have to flip together, or a perfect
    /// sync model's eye meshes pull against the look at target.
    @Test(arguments: [true, false])
    func theGazeFlipsWithTheFaceOnlyWhileMirrored(mirrored: Bool) {
        let values = perfectSync(
            translation: .zero, rotationEuler: .zero,
            blendShape: makeBlendShape(), useEyeTracking: true, mirrored: mirrored
        )

        #expect(values[Index.lookAtX] == (mirrored ? -0.4 : 0.4))
        #expect(values[Index.lookAtY] == -0.6)

        let lookInLeft = index(of: \.eyeLookInLeft)
        let lookOutLeft = index(of: \.eyeLookOutLeft)
        #expect(values[lookOutLeft] == (mirrored ? 0.7 : 0))
        #expect(values[lookInLeft] == (mirrored ? 0 : 0.7))
    }

    /// The 12 element array drives the eyes through the same gaze convention.
    @Test
    func vcamHeadTransformFlipsTheGazeWhileMirrored() {
        let values = vcamHeadTransform(
            translation: .zero, rotationEuler: .zero,
            blendShape: makeBlendShape(), useEyeTracking: true, mirrored: true, vowel: .a
        )

        #expect(values[9] == -0.4)
        #expect(values[10] == -0.6)
    }

    /// A recentred look at point has to reach a model without Perfect Sync too, so the
    /// gaze shapes, which keep the offset of looking at the screen, must not drive its eyes.
    @Test
    func vcamHeadTransformTakesTheGazeFromTheLookAtPoint() {
        var blend = BlendShape(lookAtPoint: .zero)
        blend.eyeLookDownLeft = 0.6
        blend.eyeLookInLeft = 0.3

        let values = vcamHeadTransform(
            translation: .zero, rotationEuler: .zero,
            blendShape: blend, useEyeTracking: true, mirrored: false, vowel: .a
        )

        #expect(values[9] == 0)
        #expect(values[10] == 0)
    }

    /// The default `_eyeY` mapping reaches its end at a shape weight of 0.2, so an eye angle that comes over
    /// on its own scale has to arrive as the weight ARKit gives that angle.
    @Test(arguments: [(SIMD2<Float>(1, -1), SIMD2<Float>(0.6548, -0.2456)), (SIMD2(-0.5, 1), SIMD2(-0.3274, 0.3438))])
    func vcamHeadTransformTakesAnEyeAngleAsShapeWeights(lookAtPoint: SIMD2<Float>, weights: SIMD2<Float>) {
        let values = vcamHeadTransform(
            translation: .zero, rotationEuler: .zero,
            blendShape: BlendShape(lookAtPoint: lookAtPoint), gazeScale: .vcamMotion, useEyeTracking: true,
            mirrored: false, vowel: .a
        )

        #expect(simd_distance(SIMD2(values[9], values[10]), weights) < 0.001)
    }

    @Test(arguments: [true, false])
    func perfectSyncMirrorsTheHeadPoseAndTheSidesOnlyWhileMirrored(mirrored: Bool) {
        let values = perfectSync(
            translation: .init(0.1, 0.2, 0.3), rotationEuler: .init(10, 20, 30),
            blendShape: makeBlendShape(), useEyeTracking: true, mirrored: mirrored
        )

        #expect(Array(values.prefix(6)) == (mirrored ? [-0.1, 0.2, 0.3, 10, -20, -30] : [0.1, 0.2, 0.3, 10, 20, 30]))

        let blinkLeft = index(of: \.eyeBlinkLeft)
        let blinkRight = index(of: \.eyeBlinkRight)
        #expect(values[blinkLeft] == (mirrored ? 0 : 1))
        #expect(values[blinkRight] == (mirrored ? 1 : 0))
        #expect(values.count == 60)
    }

    @Test
    func vcamHeadTransformMirrorsTheSidedBlendShapes() {
        let values = vcamHeadTransform(
            translation: .zero, rotationEuler: .zero,
            blendShape: makeBlendShape(), useEyeTracking: true, mirrored: true, vowel: .a
        )

        // Indices 6 and 7 are the left and right blink of the 12 element array
        #expect(values[6] == 0)
        #expect(values[7] == 1)
        #expect(values.count == 12)
    }

    private struct BlinkCompensation: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var blink: SIMD2<Float>
        var lookDown: SIMD2<Float> = .zero
        var mirrored = true
        var presentedBlink: SIMD2<Float>
    }

    @Test(arguments: [
        // The 0.4 blink is entirely lid follow of the 0.8 downward gaze
        BlinkCompensation(testDescription: "downward gaze reduces the lid follow share of the blink",
                          blink: .init(0.4, 0.4), lookDown: .init(0.8, 0.8), presentedBlink: .zero),
        // The compensation pairs each blink with its own eye's downward gaze,
        // which must hold without the mirroring as well.
        BlinkCompensation(testDescription: "blink compensation applies without mirroring",
                          blink: .init(0.4, 0), lookDown: .init(0.8, 0), mirrored: false, presentedBlink: .zero),
        BlinkCompensation(testDescription: "intentional blink still closes the eyes while looking down",
                          blink: .init(1, 1), lookDown: .init(1, 1), presentedBlink: .init(1, 1)),
        BlinkCompensation(testDescription: "blink is untouched without downward gaze",
                          blink: .init(0.4, 0.4), presentedBlink: .init(0.4, 0.4)),
    ])
    private func blinkIsCompensatedForTheDownwardGaze(compensation: BlinkCompensation) {
        var blend = BlendShape()
        (blend.eyeBlinkLeft, blend.eyeBlinkRight) = (compensation.blink.x, compensation.blink.y)
        (blend.eyeLookDownLeft, blend.eyeLookDownRight) = (compensation.lookDown.x, compensation.lookDown.y)

        let values = vcamHeadTransform(
            translation: .zero, rotationEuler: .zero,
            blendShape: blend, useEyeTracking: true, mirrored: compensation.mirrored, vowel: .a
        )

        // Indices 6 and 7 are the left and right blink of the 12 element array
        #expect(SIMD2(values[6], values[7]) == compensation.presentedBlink)
    }

    @Test
    func disablingEyeTrackingZeroesTheEyeChannelsOfTheShortArray() {
        let values = vcamHeadTransform(
            translation: .zero, rotationEuler: .zero,
            blendShape: makeBlendShape(), useEyeTracking: false, mirrored: true, vowel: .a
        )

        #expect(values[9] == 0)
        #expect(values[10] == 0)
    }

    /// Only the blinks need swapping: the rest of the image-space array is
    /// already mirrored.
    @Test
    func presentingImageSpaceValuesMirroredSwapsOnlyTheBlinks() {
        let values: [Float] = [0.1, 0.2, 0.3, 10, 20, 30, 0.9, 0.1, 0.5, 0.6, -0.7, 2]
        let presented = presenting(imageSpaceValues: values, mirrored: true)

        #expect(presented == [0.1, 0.2, 0.3, 10, 20, 30, 0.1, 0.9, 0.5, 0.6, -0.7, 2])
    }

    /// The presentation flips the built array, so it has to flip every channel the way
    /// `BlendShape.horizontallyMirrored()` flips the shapes it was built from
    @Test(arguments: [true, false])
    func mirroringTheArrayMirrorsTheShapesItWasBuiltFrom(useEyeTracking: Bool) {
        var blend = BlendShape(lookAtPoint: .init(0.3, -0.2))
        for (index, keyPath) in BlendShape.wireOrder.enumerated() {
            blend[keyPath: keyPath] = Float(index + 1) / 100
        }
        // The builders compensate each blink for its own eye's downward gaze before any mirroring,
        // and `horizontallyMirrored()` keeps the vertical gaze on its eye
        (blend.eyeLookDownLeft, blend.eyeLookDownRight) = (0, 0)
        let translation = SIMD3<Float>(0.1, 0.2, 0.3)
        let rotation = SIMD3<Float>(10, 20, 30)

        let mirroredArray = FaceTransformValues.mirrored(
            FaceTransformValues.perfectSync(translation: translation, rotationEuler: rotation, blendShape: blend,
                                            useEyeTracking: useEyeTracking),
            mode: .perfectSync)
        let builtMirrored = FaceTransformValues.perfectSync(
            translation: translation * SIMD3(-1, 1, 1), rotationEuler: rotation * SIMD3(1, -1, -1),
            blendShape: blend.horizontallyMirrored(), useEyeTracking: useEyeTracking)

        #expect(mirroredArray == builtMirrored)
    }

    @Test
    func presentingImageSpaceValuesUnmirroredFlipsTheLateralComponents() {
        let values: [Float] = [0.1, 0.2, 0.3, 10, 20, 30, 0.9, 0.1, 0.5, 0.6, -0.7, 2]
        let presented = presenting(imageSpaceValues: values, mirrored: false)

        #expect(presented == [-0.1, 0.2, 0.3, 10, -20, -30, 0.9, 0.1, 0.5, -0.6, -0.7, 2])
    }
}
