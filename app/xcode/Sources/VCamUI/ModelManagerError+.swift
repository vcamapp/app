import Foundation
import VCamData

extension ModelManagerError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidModelFile: String(localized: .modelFileIsBroken)
        case .invalidPackageFile: String(localized: .avatarFileIsBroken)
        case .packageFromNewerApp: String(localized: .avatarFileNeedsNewerApp)
        case .modelTooLarge: String(localized: .modelTooLargeToExport)
        case .setupTooLarge(let largest): String(localized: .setupTooLargeToExport(largest))
        case .modelListFromNewerApp: String(localized: .modelListNeedsNewerApp)
        case .archiveHasNoModel: String(localized: .archiveHasNoModel)
        case .archiveTooLarge: String(localized: .archiveTooLarge)
        case .modelURLNotFound, .invalidImage, .invalidModelDirectory: nil
        }
    }
}
