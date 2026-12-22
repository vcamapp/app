import FoundationCompat

public struct VCamAccessoryActionConfiguration: VCamActionConfiguration {
    public enum Operation: String, Codable, Sendable, CaseIterable {
        case toggle
        case putOn
        case takeOff
    }

    public var id = UUID()
    public var accessoryID = ""
    public var operation = Operation.toggle

    public static var `default`: Self { .init() }

    public func erased() -> AnyVCamActionConfiguration {
        .accessory(configuration: self)
    }
}
