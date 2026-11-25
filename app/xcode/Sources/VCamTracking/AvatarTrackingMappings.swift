import Foundation
import Observation
import VCamTrackingCore

/// Mappings that are kept with the loaded avatar, listed along with the user's own.
/// The renderer that owns the avatar applies and saves them
@MainActor
@Observable
public final class AvatarTrackingMappings {
    public static let shared = AvatarTrackingMappings()

    /// The outputs only the loaded avatar has. A mapping to one of them is kept with the avatar
    public private(set) var outputs: [Output] = []
    /// A mapping available in both modes has the same ID in each of them
    public private(set) var mappings = TrackingMappings(blendShape: [], perfectSync: [])

    /// The mapping the mapping editor should select and scroll to. The editor clears it
    public var requestedID: UUID?

    /// Adds the mappings, or replaces the ones with the same ID
    @ObservationIgnored public var save: (_ entries: [TrackingMappingEntry], _ mode: TrackingMode) -> Void = { _, _ in }
    @ObservationIgnored public var remove: (_ ids: Set<UUID>) -> Void = { _ in }
    /// Opens the settings of what the output moves
    @ObservationIgnored public var editOutput: (_ outputKey: String) -> Void = { _ in }

    public struct Output: Equatable, Sendable {
        public let key: String
        /// What the user named it
        public let title: String

        public init(key: String, title: String) {
            self.key = key
            self.title = title
        }
    }

    public init() {}

    public func update(outputs: [Output], mappings: TrackingMappings) {
        // It is also called for edits that change neither, such as while a slider is dragged
        if outputs != self.outputs {
            self.outputs = outputs
        }
        if mappings != self.mappings {
            self.mappings = mappings
        }
    }

    public func keeps(_ outputKey: String) -> Bool {
        outputs.contains { $0.key == outputKey }
    }
}
