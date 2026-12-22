import SwiftUI
import VCamControl
import VCamEntity

struct VCamActionEditorAccessoryPicker: View {
    @Binding var accessoryID: String
    @Binding var operation: VCamAccessoryActionConfiguration.Operation

    var body: some View {
        HStack {
            VCamActionEditorPicker(item: $accessoryID, items: candidates, mapValue: \.id, displayName: \.name)
            VCamActionEditorPicker(item: $operation, items: VCamAccessoryActionConfiguration.Operation.allCases) {
                String(localized: $0.localizedName)
            }
            .fixedSize()
        }
    }

    private var candidates: [WearableAccessory] {
        var accessories = AccessoryControl.provider?.accessories ?? []
        if !accessoryID.isEmpty, !accessories.contains(where: { $0.id == accessoryID }) {
            accessories.append(.init(id: accessoryID, name: String(localized: .deletedAccessory), isWorn: false))
        }
        return accessories
    }
}

private extension VCamAccessoryActionConfiguration.Operation {
    var localizedName: LocalizedStringResource {
        switch self {
        case .toggle: .accessoryToggle
        case .putOn: .accessoryPutOn
        case .takeOff: .accessoryTakeOff
        }
    }
}
