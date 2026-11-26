import Testing
import VCamTrackingCore

@Suite
struct BlinkGazeHoldTests {
    private static let interval = 1.0 / 30
    private static let front = SIMD2<Float>(0.2, 0)

    @Test
    func passesTheGazeThroughWhileTheEyeIsOpen() {
        var hold = BlinkGazeHold()
        for (index, gaze) in [SIMD2<Float>(0.2, 0), SIMD2(0.5, -0.3), SIMD2(-0.4, 0.6)].enumerated() {
            #expect(hold.filter(gaze, blink: 0.05, time: Double(index) * Self.interval) == gaze)
        }
    }

    /// The eye-look shapes report a downward gaze as the lid closes
    @Test
    func keepsTheGazeBeforeTheBlinkWhileTheEyeIsClosed() {
        var hold = BlinkGazeHold()
        _ = hold.filter(Self.front, blink: 0, time: 0)
        let blink: [(gaze: SIMD2<Float>, blink: Float)] = [(SIMD2(0.2, -0.2), 0.6), (SIMD2(0.15, -0.5), 1), (SIMD2(0.1, -0.6), 1)]
        for (index, frame) in blink.enumerated() {
            let gaze = hold.filter(frame.gaze, blink: frame.blink, time: Double(index + 1) * Self.interval)
            #expect(gaze == Self.front)
        }
    }

    @Test
    func followsAGazeThatMovedDuringTheBlinkOnceTheEyeOpens() {
        var hold = BlinkGazeHold()
        _ = hold.filter(Self.front, blink: 0, time: 0)
        _ = hold.filter(SIMD2(0.1, -0.5), blink: 1, time: Self.interval)
        let side = SIMD2<Float>(-0.7, 0)
        #expect(hold.filter(side, blink: 0, time: 2 * Self.interval) == side)
    }

    /// A half-closed eye follows at the same speed whatever the frame rate
    @Test
    func followsAPartlyClosedEyeAtTheSameSpeedAtAnyFrameRate() {
        func gaze(after seconds: Double, frameRate: Double) -> SIMD2<Float> {
            var hold = BlinkGazeHold()
            _ = hold.filter(.zero, blink: 0, time: 0)
            var result = SIMD2<Float>.zero
            for frame in 1...Int(seconds * frameRate) {
                result = hold.filter(SIMD2(0, -1), blink: 0.3, time: Double(frame) / frameRate)
            }
            return result
        }
        let at30 = gaze(after: 0.1, frameRate: 30), at60 = gaze(after: 0.1, frameRate: 60)
        #expect(at30.y < -0.1)
        #expect(at30.y > -0.9)
        #expect(abs(at30.y - at60.y) < 0.001)
    }

    @Test
    func startsOverAfterAGap() {
        var hold = BlinkGazeHold()
        _ = hold.filter(Self.front, blink: 0, time: 0)
        let later = SIMD2<Float>(0.3, -0.5)
        #expect(hold.filter(later, blink: 1, time: 1) == later)
    }
}
