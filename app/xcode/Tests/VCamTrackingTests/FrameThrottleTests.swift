import Foundation
import Testing
@testable import VCamTracking

@Suite
struct FrameThrottleTests {
    private static func passedCount(of throttle: FrameThrottle, fps: Double, jitter: TimeInterval = 0) -> Int {
        (0..<Int(fps)).count { frame in
            throttle.passes(frameAt: Double(frame) / fps + (frame.isMultiple(of: 2) ? jitter : -jitter))
        }
    }

    @Test
    func everyFramePassesWithoutAnInterval() {
        #expect(Self.passedCount(of: FrameThrottle(), fps: 30) == 30)
    }

    @Test(arguments: [0, 0.004])
    func framesAreThinnedToTheIntervalWhateverTheirJitter(_ jitter: TimeInterval) {
        let throttle = FrameThrottle()
        throttle.setMinimumInterval(0.1)

        #expect(Self.passedCount(of: throttle, fps: 30, jitter: jitter) == 10)
    }

    @Test
    func theFullRateReturnsWithTheNextFrame() {
        let throttle = FrameThrottle()
        throttle.setMinimumInterval(0.1)
        #expect(throttle.passes(frameAt: 0))
        #expect(!throttle.passes(frameAt: 0.033))

        throttle.setMinimumInterval(nil)

        #expect(throttle.passes(frameAt: 0.034))
    }

    @Test
    func aCameraWhoseClockIsBehindIsNotHeldBack() {
        let throttle = FrameThrottle()
        throttle.setMinimumInterval(0.1)
        #expect(throttle.passes(frameAt: 1000))

        #expect(throttle.passes(frameAt: 1))
    }
}
