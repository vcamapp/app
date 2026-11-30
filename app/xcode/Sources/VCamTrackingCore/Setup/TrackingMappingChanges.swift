#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import VCamEntity

/// The app's own mappings, kept as the changes from the default mappings so that later improvements to the defaults,
/// and the defaults a renderer overrides, still reach the user: the default rows changed, by their ID, the rows added,
/// and the IDs of the default rows removed. Each row belongs to one mode, as the default rows differ between the modes
public struct TrackingMappingChanges: SetupFile {
    public static let fileName = "tracking-mapping-changes.json"
    public static let currentVersion = 1
    public var version = Self.currentVersion
    private var mappings = SetupArray<TrackingMapping>()
    /// The IDs of the default rows removed, per mode
    private var removedDefaults: [String: [String]] = [:]
    public var extras: [String: SetupJSON] = [:]

    public static var fields: [SetupField<TrackingMappingChanges>] {
        [.init("version", \.version), .init("mappings", \.mappings), .init("removedDefaults", \.savedRemovedDefaults)]
    }

    private var savedRemovedDefaults: [String: [String]]? {
        get { removedDefaults.isEmpty ? nil : removedDefaults }
        set { removedDefaults = newValue ?? [:] }
    }

    public init() {}

    public var isEmpty: Bool { mappings.isEmpty && removedDefaults.isEmpty && extras.isEmpty }

    /// The default rows of `mode` with the changes, then the rows added. A default row changed in a way this version
    /// cannot use, such as by a newer version, is left out
    public func mappings(for mode: TrackingMode) -> [TrackingMapping] {
        let removed = Set(removedDefaults[mode.setupKey] ?? [])
        let saved = mappings.elements.filter { $0.isOnly(in: mode) }
        let rows = TrackingMapping.defaultMappings(for: mode).compactMap { row -> TrackingMapping? in
            guard let id = row.defaultID, !removed.contains(id) else { return nil }
            guard let change = saved.first(where: { $0.defaultID == id }) else { return row }
            return Self.usable(change, inheriting: row, in: mode)
        }
        return rows + saved.filter { $0.defaultID == nil && $0.entry(for: mode) != nil }
    }

    /// Keeps the changes that make the default rows of `mode` into `rows`
    public mutating func update(_ rows: [TrackingMapping], for mode: TrackingMode) {
        let defaults = TrackingMapping.defaultMappings(for: mode)
        let changed = rows.filter { $0.defaultID == nil || $0.hasChanges }
        // Rows not in the table are kept as they were: the rows this version cannot use, and the changes to the default
        // rows it does not have or cannot use
        let kept = mappings.elements.filter { mapping in
            guard mapping.isOnly(in: mode) else { return false }
            guard let id = mapping.defaultID else { return mapping.entry(for: mode) == nil }
            guard let row = defaults.first(where: { $0.defaultID == id }) else { return true }
            return Self.usable(mapping, inheriting: row, in: mode) == nil
        }
        mappings.elements = mappings.elements.filter { !$0.isOnly(in: mode) } + changed + kept

        // The default rows of another version that this one does not have stay removed
        let defaultIDs = defaults.compactMap(\.defaultID)
        let presentIDs = Set((rows + kept).compactMap(\.defaultID))
        let removed = defaultIDs.filter { !presentIDs.contains($0) }
            + (removedDefaults[mode.setupKey] ?? []).filter { !defaultIDs.contains($0) }
        removedDefaults[mode.setupKey] = removed.isEmpty ? nil : removed
    }

    private static func usable(_ change: TrackingMapping, inheriting row: TrackingMapping, in mode: TrackingMode) -> TrackingMapping? {
        var change = change
        change.inherit(from: row)
        return change.entry(for: mode) == nil ? nil : change
    }
}
