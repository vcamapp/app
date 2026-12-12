import Testing
import VCamBridge
import VCamMotionV1
@testable import VCamTrackingCore

@Suite
struct VCamMotionTests {
    @Test
    func decodeRawData() {
        let handRawData = VCamMotion.Hand(wrist: .init(1, 2), thumbCMC: .init(3, 4), littleMCP: .init(5, 6), thumbTip: .init(7, 8), indexTip: .init(9, 10), middleTip: .init(11, 12), ringTip: .init(13, 14), littleTip: .init(15, 16))
        var blendShape = BlendShape(lookAtPoint: .init(1, 2))
        for (index, keyPath) in BlendShape.wireOrder.enumerated() {
            blendShape[keyPath: keyPath] = Float(index + 1)
        }
        var testRawData = VCamMotion(version: 123, head: .init(translation: .init(1, 2, 3), rotation: .init(ix: 1, iy: 2, iz: 3, r: 4)), hands: .init(right: handRawData, left: handRawData), blendShape: blendShape)

        let encodedData = testRawData.dataNoCopy()
        let decodedData = VCamMotion(rawData: encodedData)
        #expect(testRawData == decodedData)
    }
}
