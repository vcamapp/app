import Foundation
import VCamEntity

extension ModelLoadError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unsupportedModel: String(localized: .modelFileIsBroken)
        case .timedOut, .loadFailed, .notReady, .fileUnreadable, .superseded: String(localized: .failedToLoadModel)
        }
    }
}
