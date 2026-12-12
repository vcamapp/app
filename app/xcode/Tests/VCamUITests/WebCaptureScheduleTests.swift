import Testing
@testable import VCamUI

@Suite
struct WebCaptureScheduleTests {
    /// `fps` ticks over `seconds` from `start`, capturing on each tick that is due. Returns the times captured
    private func captures(_ schedule: inout WebCaptureSchedule, from start: Double = 0, seconds: Double, fps: Double = 30) -> [Double] {
        (0..<Int((seconds * fps).rounded())).compactMap { index in
            let time = start + Double(index) / fps
            guard schedule.isDue(at: time) else { return nil }
            schedule.noteCapture(at: time)
            return time
        }
    }

    @Test
    func anUnchangedPageIsCapturedOnceASecond() {
        var schedule = WebCaptureSchedule()
        #expect(captures(&schedule, seconds: 3).count == 3)
    }

    @Test
    func aChangeIsCapturedOnTheNextTick() {
        var schedule = WebCaptureSchedule()
        _ = captures(&schedule, seconds: 0.5)
        schedule.noteChange(inFrame: "main", isMoving: false, at: 0.5)
        #expect(schedule.isDue(at: 0.5))
        schedule.noteCapture(at: 0.5)
        #expect(!schedule.isDue(at: 0.6))
    }

    @Test
    func aMovingFrameIsCapturedOnEveryTickUntilItStops() {
        var schedule = WebCaptureSchedule()
        schedule.noteChange(inFrame: "main", isMoving: true, at: 0)
        #expect(captures(&schedule, seconds: 1).count == 30)
        schedule.noteChange(inFrame: "main", isMoving: false, at: 1)
        #expect(captures(&schedule, from: 1, seconds: 2).count == 2)
    }

    @Test
    func anotherFrameStoppingDoesNotStopAMovingFrame() {
        var schedule = WebCaptureSchedule()
        schedule.noteChange(inFrame: "main", isMoving: true, at: 0)
        schedule.noteChange(inFrame: "chat", isMoving: false, at: 0)
        #expect(captures(&schedule, seconds: 1).count == 30)
    }

    /// A frame removed without saying it stopped can't keep the page captured on every tick
    @Test
    func aMovingFrameThatStopsReportingIsTakenToHaveStopped() {
        var schedule = WebCaptureSchedule()
        schedule.noteChange(inFrame: "main", isMoving: true, at: 0)
        _ = captures(&schedule, seconds: WebCaptureSchedule.movingReportLifetime)
        #expect(captures(&schedule, from: WebCaptureSchedule.movingReportLifetime, seconds: 2).count == 2)
    }
}
