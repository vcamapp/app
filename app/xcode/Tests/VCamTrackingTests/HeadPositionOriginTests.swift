import Testing
@testable import VCamTracking

@Suite
struct HeadPositionOriginTests {
    @Test
    func depthStartsAtTheFirstSampleAndACalibrationMakesTheLatestPositionTheOrigin() {
        var origin = HeadPositionOrigin()
        var values: [Float] = [0.1, -0.2, -0.4, 10]
        origin.rebase(&values)
        #expect(values == [0.1, -0.2, 0, 10])
        values = [0.1, -0.2, -0.3, 10]
        origin.rebase(&values)
        #expect(abs(values[2] - 0.1) < 1e-6)

        origin.calibrate()
        values = [0.15, -0.25, -0.3, 10]
        origin.rebase(&values)
        #expect(abs(values[0] - 0.05) < 1e-6 && abs(values[1] + 0.05) < 1e-6 && values[2] == 0 && values[3] == 10)
    }

    @Test
    func depthStartsAgainAfterAStopButTheCalibrationStays() {
        var origin = HeadPositionOrigin()
        var values: [Float] = [0, 0, -0.4]
        origin.rebase(&values)
        origin.restart()
        values = [0, 0, -0.55]
        origin.rebase(&values)
        #expect(values == [0, 0, 0])

        values = [0.1, 0.2, -0.5]
        origin.rebase(&values)
        origin.calibrate()
        origin.restart()
        values = [0.1, 0.2, -0.7]
        origin.rebase(&values)
        #expect(abs(values[2] + 0.2) < 1e-6 && values[0] == 0 && values[1] == 0)
    }
}
