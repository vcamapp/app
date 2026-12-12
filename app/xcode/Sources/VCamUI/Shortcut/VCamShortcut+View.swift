import Foundation
import VCamEntity
import SwiftUI

public extension VCamShortcut {
    var icon: Image {
        if let iconName {
            return Image(systemName: iconName)
        }
        return configurations.first?.icon ?? Image(systemName: "star.fill")
    }
}
