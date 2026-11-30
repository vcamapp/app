#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import VCamEntity

/// The app's own mappings, kept as the changes from the default mappings so that later improvements to the defaults,
/// and the defaults a renderer overrides, still reach the user: the default rows changed, the rows added, and the
/// default rows removed. Each row belongs to one mode, as the default rows differ between the modes
public struct TrackingMappingChanges: SetupFile {
    public static let fileName = "tracking-mappings.json"
    public static let currentVersion = 1
    public var version = Self.currentVersion
    private var mappings = SetupArray<TrackingMapping>()
    /// The default rows removed, per mode, by their input and output
    private var removedDefaults: [String: SetupArray<DefaultRow>] = [:]
    public var extras: [String: SetupJSON] = [:]

    public static var fields: [SetupField<TrackingMappingChanges>] {
        [.init("version", \.version), .init("mappings", \.mappings), .init("removedDefaults", \.savedRemovedDefaults)]
    }

    private var savedRemovedDefaults: [String: SetupArray<DefaultRow>]? {
        get { removedDefaults.isEmpty ? nil : removedDefaults }
        set { removedDefaults = newValue ?? [:] }
    }

    public init() {}

    public var isEmpty: Bool { mappings.isEmpty && removedDefaults.isEmpty && extras.isEmpty }

    /// The default rows of `mode` with the changes, then the rows added
    public func mappings(for mode: TrackingMode) -> [TrackingMapping] {
        let removed = removedDefaults[mode.setupKey]?.elements ?? []
        var saved = mappings.elements.filter { $0.isOnly(in: mode) }
        var rows: [TrackingMapping] = []
        for row in TrackingMapping.defaultMappings(for: mode) where !removed.contains(where: { $0.matches(row) }) {
            if let index = saved.firstIndex(where: row.isSameRow) {
                rows.append(saved.remove(at: index))
            } else {
                rows.append(row)
            }
        }
        return rows + saved.filter { $0.entry(for: mode) != nil }
    }

    /// Keeps the changes that make the default rows of `mode` into `rows`
    public mutating func update(_ rows: [TrackingMapping], for mode: TrackingMode) {
        let defaults = TrackingMapping.defaultMappings(for: mode)
        var unmatched = defaults
        let isDefaultRow = rows.map { row in
            guard let index = unmatched.firstIndex(where: row.isSameRow) else { return false }
            unmatched.remove(at: index)
            return true
        }
        let changed = rows.indices.filter { index in
            guard isDefaultRow[index] else { return true }
            // Read back, the first row of a pair takes the place of the default row, so an unchanged one is still
            // written ahead of a row added with the same input and output
            return rows[index].hasChanges || rows[(index + 1)...].contains(where: rows[index].isSameRow)
        }.map { rows[$0] }
        // Rows of a newer version are not in the table, and are kept as they were
        let unresolved = mappings.elements.filter { $0.isOnly(in: mode) && $0.entry(for: mode) == nil }
        mappings.elements = mappings.elements.filter { !$0.isOnly(in: mode) } + changed + unresolved

        // Default rows of another version that this one does not have are kept, as are the entries it cannot read
        let saved = removedDefaults[mode.setupKey] ?? SetupArray()
        var removed = SetupArray<DefaultRow>()
        removed.elements = unmatched.map(DefaultRow.init) + saved.elements.filter { row in !defaults.contains(where: row.matches) }
        removed.unknown = saved.unknown
        removedDefaults[mode.setupKey] = removed.isEmpty ? nil : removed
    }

    /// A default row, told apart by its input and output, as one input may have several default rows in a later version
    struct DefaultRow: SetupObject, Sendable, Equatable {
        var source = TrackingMapping.Source.tracking("")
        var output = TrackingMapping.Output()
        var extras: [String: SetupJSON] = [:]

        static var fields: [SetupField<DefaultRow>] { [.init("source", \.source), .init("output", \.output)] }

        init() {}

        init(_ mapping: TrackingMapping) {
            source = mapping.source
            output.destination = mapping.output.destination
        }

        func matches(_ mapping: TrackingMapping) -> Bool {
            source == mapping.source && output.destination == mapping.output.destination
        }
    }
}
