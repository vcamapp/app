import Testing
@testable import VCamTracking

@Suite
struct HeadPositionOriginTests {
    @Test
    func valuesPassThroughUntilACalibrationMakesTheLatestPositionTheOrigin() {
        var origin = HeadPositionOrigin()
        var values: [Float] = [0.1, -0.2, 0.3, 10]
        origin.rebase(&values, mirrored: false)
        #expect(values == [0.1, -0.2, 0.3, 10])

        origin.calibrate()
        values = [0.15, -0.25, 0.3, 10]
        origin.rebase(&values, mirrored: false)
        #expect(abs(values[0] - 0.05) < 1e-6 && abs(values[1] + 0.05) < 1e-6 && values[2] == 0 && values[3] == 10)
    }

    /// Mirroring negates x, and the origin with it
    @Test
    func originFollowsTheMirrorSetting() {
        var origin = HeadPositionOrigin()
        var values: [Float] = [0.1, 0, 0]
        origin.rebase(&values, mirrored: false)
        origin.calibrate()
        values = [-0.15, 0, 0]
        origin.rebase(&values, mirrored: true)
        #expect(abs(values[0] + 0.05) < 1e-6)
    }
}
