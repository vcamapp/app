import Foundation
import VCamEntity

extension VCamScene.ObjectType {
    var localizedName: String {
        switch self {
        case .avatar:
            String(localized: .model)
        case .image:
            String(localized: .image)
        case .video:
            String(localized: .video)
        case .screen:
            String(localized: .screen)
        case .captureDevice:
            String(localized: .videoCapture)
        case .web:
            String(localized: .web)
        case .text:
            String(localized: .text)
        case .wind:
            String(localized: .wind)
        }
    }
}
