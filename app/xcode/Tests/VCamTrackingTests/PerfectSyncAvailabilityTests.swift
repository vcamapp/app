import Testing
import VCamBridgeTesting
import VCamData
@testable import VCamTracking

@MainActor
@Suite(.serialized)
struct PerfectSyncAvailabilityTests {
    @Test(arguments: [true, false])
    func syncPublishesWhatTheLoadedModelSupports(_ isSupported: Bool) {
        let backend = RecordingAvatarBackend(hasPerfectSyncBlendShape: !isSupported)
        backend.attached {
            Tracking.shared.syncPerfectSyncAvailability()
            backend.hasPerfectSyncBlendShape = isSupported
            Tracking.shared.syncPerfectSyncAvailability()
        }

        #expect(UniState.shared.hasPerfectSyncBlendShape == isSupported)
    }
}
