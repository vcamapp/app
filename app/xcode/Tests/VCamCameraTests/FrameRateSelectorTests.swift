import Testing
import CoreMedia
import VCamCamera

@Suite
struct FrameRateSelectorTests {
    private struct SingleRange: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var targetFPS: Float64
        var range: MockAVFrameRateRange?
        var frameDuration: CMTime
    }

    @Test(arguments: [
        SingleRange(
            testDescription: "out of range low",
            targetFPS: 16,
            range: .init(
                minFrameDuration: CMTime(value: 1000000, timescale: 45000000),
                maxFrameDuration: CMTime(value: 1000000, timescale: 30000000)
            ),
            frameDuration: CMTime(value: 1000000, timescale: 30000000)
        ),
        SingleRange(
            testDescription: "out of range high",
            targetFPS: 60,
            range: .init(
                minFrameDuration: CMTime(value: 1000000, timescale: 30000000),
                maxFrameDuration: CMTime(value: 1000000, timescale: 15000000)
            ),
            frameDuration: .init(value: 1, timescale: 30)
        ),
        SingleRange(
            testDescription: "in range",
            targetFPS: 45,
            range: .init(
                minFrameDuration: CMTime(value: 1000000, timescale: 60000000),
                maxFrameDuration: CMTime(value: 1000000, timescale: 30000000)
            ),
            frameDuration: .init(value: 1, timescale: 45)
        ),
        SingleRange(testDescription: "empty", targetFPS: 45, range: nil, frameDuration: .invalid),
        // Webcams such as the Razer Kiyo report rates a hair off the integer
        SingleRange(
            testDescription: "non-integer fps above",
            targetFPS: 30,
            range: .init(
                minFrameDuration: CMTime(value: 1000000, timescale: 30000030),
                maxFrameDuration: CMTime(value: 1000000, timescale: 30000030)
            ),
            frameDuration: CMTime(value: 1000000, timescale: 30000030)
        ),
        SingleRange(
            testDescription: "non-integer fps below",
            targetFPS: 30,
            range: .init(
                minFrameDuration: CMTime(value: 1000000, timescale: 29999970),
                maxFrameDuration: CMTime(value: 1000000, timescale: 29999970)
            ),
            frameDuration: CMTime(value: 1000000, timescale: 29999970)
        ),
        SingleRange(
            testDescription: "non-integer fps range",
            targetFPS: 30,
            range: .init(
                minFrameDuration: CMTime(value: 1000000, timescale: 30000030),
                maxFrameDuration: CMTime(value: 1000000, timescale: 29999970)
            ),
            frameDuration: .init(value: 1000000, timescale: 1000000 * 30)
        ),
    ])
    private func recommendsARateOfASingleRange(_ single: SingleRange) {
        expectRecommendedFrameRate(
            targetFPS: single.targetFPS,
            ranges: single.range.map { [$0] } ?? [],
            min: single.frameDuration,
            max: single.frameDuration
        )
    }

    @Test
    func nonIntegerNonContinuous() {
        let ranges: [MockAVFrameRateRange] = [
            MockAVFrameRateRange(
                minFrameDuration: CMTime(value: 1001, timescale: 3000),
                maxFrameDuration: CMTime(value: 1001, timescale: 3000)
            ),
            MockAVFrameRateRange(
                minFrameDuration: CMTime(value: 1000000, timescale: 25000000),
                maxFrameDuration: CMTime(value: 1000000, timescale: 25000000)
            ),
            MockAVFrameRateRange(
                minFrameDuration: CMTime(value: 1000000, timescale: 23999980),
                maxFrameDuration: CMTime(value: 1000000, timescale: 23999980)
            ),
            MockAVFrameRateRange(
                minFrameDuration: CMTime(value: 1000000, timescale: 14999992),
                maxFrameDuration: CMTime(value: 1000000, timescale: 14999992)
            ),
        ]
        expectRecommendedFrameRate(targetFPS: 5, ranges: ranges, min: ranges[0].minFrameDuration, max: ranges[0].maxFrameDuration)
        expectRecommendedFrameRate(targetFPS: 10, ranges: ranges, min: ranges[0].minFrameDuration, max: ranges[0].maxFrameDuration)
        expectRecommendedFrameRate(targetFPS: 15, ranges: ranges, min: ranges[3].minFrameDuration, max: ranges[3].maxFrameDuration)
        expectRecommendedFrameRate(targetFPS: 23, ranges: ranges, min: ranges[3].minFrameDuration, max: ranges[3].maxFrameDuration)
        expectRecommendedFrameRate(targetFPS: 24, ranges: ranges, min: ranges[2].minFrameDuration, max: ranges[2].maxFrameDuration)
        expectRecommendedFrameRate(targetFPS: 29, ranges: ranges, min: ranges[1].minFrameDuration, max: ranges[1].maxFrameDuration)
    }

    @Test
    func belowAllOverlappingRanges() {
        // With 30-60 fps and 15-120 fps, a request below both must pick the range
        // that can go lowest (15 fps), not the one with the smallest maximum (30 fps)
        let ranges: [MockAVFrameRateRange] = [
            MockAVFrameRateRange(
                minFrameDuration: CMTime(value: 1, timescale: 60),
                maxFrameDuration: CMTime(value: 1, timescale: 30)
            ),
            MockAVFrameRateRange(
                minFrameDuration: CMTime(value: 1, timescale: 120),
                maxFrameDuration: CMTime(value: 1, timescale: 15)
            ),
        ]
        expectRecommendedFrameRate(targetFPS: 10, ranges: ranges, min: ranges[1].maxFrameDuration, max: ranges[1].maxFrameDuration)
    }

    @Test
    func supportsFrameRate() {
        let range = MockAVFrameRateRange(
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 30)
        )
        #expect(FrameRateSelector.supportsFrameRate(30, ranges: [range]))
        #expect(FrameRateSelector.supportsFrameRate(45, ranges: [range]))
        #expect(FrameRateSelector.supportsFrameRate(60, ranges: [range]))
        #expect(!FrameRateSelector.supportsFrameRate(24, ranges: [range]))
        #expect(!FrameRateSelector.supportsFrameRate(120, ranges: [range]))
        #expect(!FrameRateSelector.supportsFrameRate(30, ranges: [MockAVFrameRateRange]()))
    }

    @Test
    func effectiveFrameRate() {
        #expect(FrameRateSelector.effectiveFrameRate(of: CMTime(value: 1, timescale: 30)) == 30)
        #expect(FrameRateSelector.effectiveFrameRate(of: CMTime(value: 1000000, timescale: 30000030)) == 30)
        #expect(FrameRateSelector.effectiveFrameRate(of: .invalid) == nil)
    }

    private func expectRecommendedFrameRate(
        targetFPS: Float64,
        ranges: [MockAVFrameRateRange],
        min: CMTime,
        max: CMTime
    ) {
        let result = FrameRateSelector.recommendedFrameRate(targetFPS: targetFPS, supportedFrameRateRanges: ranges)
        #expect(result.minFrameDuration == min)
        #expect(result.maxFrameDuration == max)
    }
}

private struct MockAVFrameRateRange: AVFrameRateRangeProtocol {
    init(minFrameDuration: CMTime, maxFrameDuration: CMTime) {
        self.minFrameRate = 1 / maxFrameDuration.seconds
        self.maxFrameRate = 1 / minFrameDuration.seconds
        self.minFrameDuration = minFrameDuration
        self.maxFrameDuration = maxFrameDuration
    }

    var minFrameRate: Float64
    var maxFrameRate: Float64
    var minFrameDuration: CMTime
    var maxFrameDuration: CMTime
}
