import Foundation
import Testing
@testable import VCamData
import VCamEntity

@Suite
struct LastVRoidHubModelTests {
    @Test
    func lastUsedRoundTripsAndClears() {
        let original = VRoidHubModelReference.lastUsed
        defer { VRoidHubModelReference.lastUsed = original }

        let reference = VRoidHubModelReference(characterModelID: "model-1", characterModelVersionID: "version-1")
        VRoidHubModelReference.lastUsed = reference
        #expect(VRoidHubModelReference.lastUsed == reference)

        VRoidHubModelReference.lastUsed = nil
        #expect(VRoidHubModelReference.lastUsed == nil)
        #expect(UserDefaults.standard.object(forKey: UserDefaults.Key<VRoidHubModelReference?>.lastVRoidModel.rawValue) == nil)
    }
}
