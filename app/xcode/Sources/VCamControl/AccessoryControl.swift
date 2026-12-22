import VCamEntity

/// Something the avatar can wear
public struct WearableAccessory: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let isWorn: Bool

    public init(id: String, name: String, isWorn: Bool) {
        self.id = id
        self.name = name
        self.isWorn = isWorn
    }
}

public enum AccessoryControlError: Error {
    case notFound
    case avatarNotLoaded
    /// The avatar has no place to put it, or its model cannot be read
    case notWearable
}

/// The accessories the avatar wears, behind an injected provider: the renderer knows what can be worn and how
@MainActor
public enum AccessoryControl {
    /// nil in an app whose avatar cannot wear accessories
    public static var provider: (any AccessoryControlling)?

    public static func perform(_ operation: VCamAccessoryActionConfiguration.Operation, id: String) async throws {
        guard let provider, let accessory = provider.accessories.first(where: { $0.id == id }) else {
            throw AccessoryControlError.notFound
        }
        let isWorn = switch operation {
        case .toggle: !accessory.isWorn
        case .putOn: true
        case .takeOff: false
        }
        try await provider.setWorn(isWorn, id: id)
    }
}

@MainActor
public protocol AccessoryControlling: AnyObject {
    /// In the order the app shows them
    var accessories: [WearableAccessory] { get }
    /// Finishes when the avatar has changed. An accessory that could not be put on is not left worn
    func setWorn(_ isWorn: Bool, id: String) async throws
}
