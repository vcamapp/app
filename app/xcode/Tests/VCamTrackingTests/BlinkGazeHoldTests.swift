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

    /// The gaze has dipped by the time the lid covers the eye, so the hold goes back to before the lid moved
    @Test
    func goesBackToTheGazeBeforeTheLidMoved() {
        var hold = BlinkGazeHold()
        _ = hold.filter(Self.front, blink: 0, time: 0)
        _ = hold.filter(SIMD2(0.2, -0.1), blink: 0.05, time: Self.interval)
        #expect(hold.filter(SIMD2(0.2, -0.3), blink: 0.2, time: 2 * Self.interval) == Self.front)
    }

    /// The eyes are still low while the lid is most of the way back up
    @Test
    func keepsTheGazeUntilTheLidIsBack() {
        var hold = BlinkGazeHold()
        for (index, blink) in [Float(0), 0.7, 1, 0.6, 0.4, 0.3].enumerated() {
            let gaze = SIMD2<Float>(0.2, blink == 0 ? 0 : -0.5)
            #expect(hold.filter(gaze, blink: blink, time: Double(index) * Self.interval) == Self.front)
        }
    }

    @Test
    func followsAGazeThatMovedDuringTheBlinkOnceTheEyeOpens() {
        var hold = BlinkGazeHold()
        _ = hold.filter(Self.front, blink: 0, time: 0)
        _ = hold.filter(SIMD2(0.1, -0.5), blink: 1, time: Self.interval)
        let side = SIMD2<Float>(-0.7, 0)
        let gazes = (2..<14).map { hold.filter(side, blink: 0, time: Double($0) * Self.interval) }
        #expect(gazes[0] == Self.front)
        #expect(zip(gazes, gazes.dropFirst()).allSatisfy { $0.x >= $1.x && $0.x - $1.x < 0.5 })
        #expect(gazes.last == side)
    }

    /// Lids that stay partly closed are a squint, or follow a gaze down
    @Test(arguments: [30.0, 60])
    func letsTheGazeOfAPartlyClosedEyeGo(frameRate: Double) {
        func gaze(after seconds: Double) -> SIMD2<Float> {
            var hold = BlinkGazeHold()
            _ = hold.filter(.zero, blink: 0, time: 0)
            var result = SIMD2<Float>.zero
            for frame in 1...Int((seconds * frameRate).rounded()) {
                result = hold.filter(SIMD2(0, -1), blink: 0.3, time: Double(frame) / frameRate)
            }
            return result
        }
        #expect(gaze(after: 0.15) == .zero)
        #expect(gaze(after: 0.6) == SIMD2(0, -1))
    }

    @Test
    func startsOverAfterAGap() {
        var hold = BlinkGazeHold()
        _ = hold.filter(Self.front, blink: 0, time: 0)
        let later = SIMD2<Float>(0.3, -0.5)
        #expect(hold.filter(later, blink: 1, time: 1) == later)
    }
}
