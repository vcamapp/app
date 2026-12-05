import Foundation
import Testing
import VCamBridge
import VCamBridgeTesting
import VCamControl
import VCamEntity

#if FEATURE_3
extension RecordingWhileSuspendedTests {
    @MainActor
    @Suite
    struct AvatarControlTests {
        @Test
        func loadVRoidModelFinishesWhenTheRendererHasLoadedIt() async throws {
            let backend = RecordingAvatarBackend()
            try await backend.attached {
                try await AvatarControl.load(vroidModelFileURL: URL(filePath: "/tmp/vroid.vrm"))
            }
            #expect(backend.calls == [.loadModel(path: "/tmp/vroid.vrm", source: .vroidHub)])
        }

        @Test
        func loadVRoidModelThrowsWhatTheRendererFailedWith() async {
            let backend = RecordingAvatarBackend()
            backend.failure = ModelLoadError.loadFailed
            await #expect(throws: ModelLoadError.loadFailed) {
                try await backend.attached {
                    try await AvatarControl.load(vroidModelFileURL: URL(filePath: "/tmp/vroid.vrm"))
                }
            }
        }

        @Test
        func theEventWaitsForTheRendererToFinish() {
            var loaded: [UUID?] = []
            AvatarControl.onLoad = { loaded.append($0) }
            defer {
                AvatarControl.onLoad = nil
            }

            AvatarControl.didFinishLoading(succeeded: false)
            #expect(loaded.isEmpty)

            AvatarControl.didFinishLoading(succeeded: true)
            #expect(loaded == [nil])
        }

        @Test
        func aVRoidLoadIsReportedAsOutsideTheLibrary() async throws {
            var loaded: [UUID?] = []
            AvatarControl.onLoad = { loaded.append($0) }
            defer {
                AvatarControl.onLoad = nil
            }
            try await RecordingAvatarBackend().attached {
                try await AvatarControl.load(vroidModelFileURL: URL(filePath: "/tmp/vroid.vrm"))
            }
            #expect(loaded.isEmpty)

            AvatarControl.didFinishLoading(succeeded: true)

            #expect(loaded == [nil])
        }
    }
}
#endif
