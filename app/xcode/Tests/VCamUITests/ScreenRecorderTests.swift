import CoreMedia
import Testing
@testable import VCamUI

@MainActor
@Suite
struct ScreenRecorderTests {
    private static let unwatchedInterval = CMTime(value: 1, timescale: CMTimeScale(RenderTextureManager.unwatchedFPS))

    private static func frameInterval(of recorder: ScreenRecorder, requesting interval: CMTime? = nil) -> CMTime {
        recorder.streamConfiguration(for: .init(minimumFrameInterval: interval)).minimumFrameInterval
    }

    @Test
    func aScreenNobodySeesIsCapturedOnlyAsOftenAsTheOutputIsComposited() {
        let recorder = ScreenRecorder()
        let seenInterval = Self.frameInterval(of: recorder)
        #expect(seenInterval < Self.unwatchedInterval)

        recorder.setOutputWatched(false)
        #expect(Self.frameInterval(of: recorder) == Self.unwatchedInterval)

        recorder.setObjectHidden(true)
        recorder.setOutputWatched(true)
        #expect(Self.frameInterval(of: recorder) == Self.unwatchedInterval)

        recorder.setObjectHidden(false)
        #expect(Self.frameInterval(of: recorder) == seenInterval)
    }

    @Test
    func aCaptureAlreadySlowerThanTheOutputKeepsItsInterval() {
        let recorder = ScreenRecorder()
        let interval = CMTime(value: 1, timescale: 1)

        recorder.setOutputWatched(false)

        #expect(Self.frameInterval(of: recorder, requesting: interval) == interval)
    }
}
