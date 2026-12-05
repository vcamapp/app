import Testing
import VCamEntity
@testable import VCamTrackingCore

/// "Left" has to mean the subject's left eye whether or not the presentation is mirrored.
@Suite
struct BlinkSourceValuesTests {
    private func values(for mode: TrackingMode, left: Float, right: Float) -> [Float] {
        let keys = TrackingMappingEntry.trackingValueKeys(for: mode)
        var values = keys.indices.map { Float($0) / 100 }
        values[index(of: mode == .blendShape ? "_blinkL" : "EyeBlinkLeft", in: keys)] = left
        values[index(of: mode == .blendShape ? "_blinkR" : "EyeBlinkRight", in: keys)] = right
        return values
    }

    private func blinks(of values: [Float], mode: TrackingMode) -> (left: Float, right: Float) {
        let keys = TrackingMappingEntry.trackingValueKeys(for: mode)
        return (
            values[index(of: mode == .blendShape ? "_blinkL" : "EyeBlinkLeft", in: keys)],
            values[index(of: mode == .blendShape ? "_blinkR" : "EyeBlinkRight", in: keys)]
        )
    }

    private func index(of key: String, in keys: [String]) -> Int {
        keys.firstIndex(of: key)!
    }

    @Test(arguments: [TrackingMode.blendShape, .perfectSync])
    func bothLeavesTheArrayUntouched(mode: TrackingMode) {
        let input = values(for: mode, left: 0.2, right: 0.8)
        #expect(BlinkSourceValues.applying(.both, to: input, mode: mode) == input)
    }

    @Test(arguments: [TrackingMode.blendShape, .perfectSync])
    func oneEyeCopiesTheSubjectsEyeToBoth(mode: TrackingMode) {
        let anatomical = values(for: mode, left: 0.2, right: 0.8)
        for mirrored in [false, true] {
            let left = FacePresentation.presenting(anatomical, mode: mode, blinkSource: .left, mirrored: mirrored)
            let right = FacePresentation.presenting(anatomical, mode: mode, blinkSource: .right, mirrored: mirrored)
            #expect(blinks(of: left, mode: mode) == (0.2, 0.2))
            #expect(blinks(of: right, mode: mode) == (0.8, 0.8))
        }
    }

    @Test(arguments: [TrackingMode.blendShape, .perfectSync])
    func autoKeepsTheTrackedPairOpen(mode: TrackingMode) {
        let input = values(for: mode, left: 0.2, right: 0.8)
        let output = BlinkSourceValues.applying(.auto, to: input, mode: mode)
        #expect(blinks(of: output, mode: mode) == (0, 0))
    }

    @Test(arguments: [TrackingMode.blendShape, .perfectSync])
    func onlyTheBlinkPairChanges(mode: TrackingMode) {
        let keys = TrackingMappingEntry.trackingValueKeys(for: mode)
        let input = values(for: mode, left: 0.2, right: 0.8)
        for source in BlinkSource.allCases {
            let output = BlinkSourceValues.applying(source, to: input, mode: mode)
            for (index, key) in keys.enumerated() where !key.lowercased().contains("blink") {
                #expect(output[index] == input[index], "\(source) changed \(key)")
            }
        }
    }
}
