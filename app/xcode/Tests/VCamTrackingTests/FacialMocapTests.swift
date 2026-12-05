import Testing
import VCamEntity
@testable import VCamTrackingCore

@Suite
struct FacialMocapTests {
    private func presented(_ values: [Float], mode: TrackingMode, mirrored: Bool) -> [Float] {
        FacePresentation.presenting(values, mode: mode, blinkSource: .both, mirrored: mirrored)
    }

    @Test
    func decodeRawData() throws {
        let testData = "mouthSmile_R&0|eyeLookOut_L&0|mouthUpperUp_L&11|eyeWide_R&0|mouthClose&8|mouthPucker&4|mouthRollLower&9|eyeBlink_R&7|eyeLookDown_L&17|cheekSquint_R&11|eyeBlink_L&7|tongueOut&0|jawRight&0|eyeLookIn_R&6|cheekSquint_L&11|mouthDimple_L&10|mouthPress_L&4|eyeSquint_L&11|mouthRight&0|mouthShrugLower&9|eyeLookUp_R&0|eyeLookOut_R&0|mouthPress_R&5|cheekPuff&2|jawForward&11|mouthLowerDown_L&9|mouthFrown_L&6|mouthShrugUpper&26|browOuterUp_L&4|browInnerUp&20|mouthDimple_R&10|browDown_R&0|mouthUpperUp_R&10|mouthRollUpper&8|mouthFunnel&12|mouthStretch_R&21|mouthFrown_R&13|eyeLookDown_R&17|jawOpen&12|jawLeft&0|browDown_L&0|mouthSmile_L&0|noseSneer_R&18|mouthLowerDown_R&8|noseSneer_L&21|eyeWide_L&0|mouthStretch_L&21|browOuterUp_R&4|eyeLookIn_L&4|eyeSquint_R&11|eyeLookUp_L&0|mouthLeft&1|=head#-21.488958,-6.038993,-6.6019735,-0.030653415,-0.10287084,-0.6584072|rightEye#6.0297494,2.4403017,0.25649446|leftEye#6.034903,-1.6660284,-0.17520553|"

        let decoded = try #require(FacialMocapData(rawData: testData))
        #expect(decoded.blendShape.mouthUpperUpLeft == 0.11)
        #expect(decoded.head == .init(
            rotation: .init(-21.488958, -6.038993, -6.6019735),
            translation: .init(-0.030653415, -0.10287084, -0.6584072)
        ))
        #expect(decoded.blendShape.lookAtPoint == .init(-0.020375613, -0.46402508))
    }

    @Test
    func headTranslationIsIncludedInTrackingOutput() throws {
        let testData = "jawOpen&12|eyeBlink_L&7|eyeBlink_R&8|=head#-21.488958,-6.038993,-6.6019735,-0.030653415,-0.10287084,-0.6584072|rightEye#6.0297494,2.4403017,0.25649446|leftEye#6.034903,-1.6660284,-0.17520553|"

        let decoded = try #require(FacialMocapData(rawData: testData))

        #expect(Array(presented(decoded.vcamHeadTransform(useEyeTracking: false), mode: .blendShape, mirrored: true)[0...2]) == [
            0.030653415,
            -0.10287084,
            -0.6584072
        ])
        #expect(Array(presented(decoded.perfectSync(useEyeTracking: false), mode: .perfectSync, mirrored: true)[0...2]) == [
            0.030653415,
            -0.10287084,
            -0.6584072
        ])
    }

    /// The relayed ARKit shapes come through the mirror (`eyeBlink_L` is the
    /// subject's right eye), so the mirrored presentation is the one that keeps
    /// them as they arrived.
    @Test
    func blinkSidesFollowThePresentation() throws {
        let testData = "eyeBlink_L&80|=head#0,0,0,0,0,0|rightEye#0,0,0|leftEye#0,0,0|"

        let decoded = try #require(FacialMocapData(rawData: testData))

        let mirrored = presented(decoded.vcamHeadTransform(useEyeTracking: true), mode: .blendShape, mirrored: true)
        #expect(mirrored[6] == 0.8)
        #expect(mirrored[7] == 0)

        let unmirrored = presented(decoded.vcamHeadTransform(useEyeTracking: true), mode: .blendShape, mirrored: false)
        #expect(unmirrored[6] == 0)
        #expect(unmirrored[7] == 0.8)
    }

    /// The relayed gaze comes through the mirror as well.
    @Test
    func gazeFollowsThePresentation() throws {
        let testData = "eyeLookIn_L&50|=head#0,0,0,0,0,0|rightEye#0,19,0|leftEye#0,19,0|"

        let decoded = try #require(FacialMocapData(rawData: testData))
        #expect(decoded.blendShape.lookAtPoint.x == -1)

        let mirrored = presented(decoded.perfectSync(useEyeTracking: true), mode: .perfectSync, mirrored: true)
        #expect(mirrored[6] == -1)

        let unmirrored = presented(decoded.perfectSync(useEyeTracking: true), mode: .perfectSync, mirrored: false)
        #expect(unmirrored[6] == 1)
    }
}
