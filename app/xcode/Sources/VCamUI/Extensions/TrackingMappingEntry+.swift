import Foundation
import VCamBridge
import VCamTrackingCore

public extension TrackingMappingEntry {
    static func localizedTitle(of key: String) -> String {
        guard key.hasPrefix("_") else {
            return key
        }

        return String(localized: String.LocalizationValue(stringLiteral: "trackingInput_" + key), bundle: .module)
    }
}
