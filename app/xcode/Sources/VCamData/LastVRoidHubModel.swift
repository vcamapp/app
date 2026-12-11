import Foundation
import VCamDefaults
import VCamEntity

extension VRoidHubModelReference: UserDefaultsJSONValue {}

public extension VRoidHubModelReference {
    /// The VRoid Hub model currently in use, or nil when the last loaded
    /// avatar came from anywhere else
    static var lastUsed: VRoidHubModelReference? {
        get { UserDefaults.standard.value(for: .lastVRoidModel) }
        set { UserDefaults.standard.set(newValue, for: .lastVRoidModel) }
    }
}

public extension UserDefaults.Key {
    static var lastVRoidModel: UserDefaults.Key<VRoidHubModelReference?> { .init("vc_last_vroid_model", default: nil) }
}
