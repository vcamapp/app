#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import VCamEntity

/// The app's own mappings, kept as the changes from the default mappings so that later improvements to the defaults,
/// and the defaults a renderer overrides, still reach the user: the default rows changed, by their ID, the rows added,
/// and the IDs of the default rows removed. The default rows belong to one mode each, as they differ between the modes.
/// An added row without a mode works in every mode that has its input, as an avatar's row does
public struct TrackingMappingChanges: SetupFile {
    public static let fileName = "tracking-mapping-changes.json"
    public static let currentVersion = 1
    public var version = Self.currentVersion
    private var mappings = SetupArray<TrackingMapping>()
    private var removedDefaults = RemovedDefaults()
    public var extras: [String: SetupJSON] = [:]

    public static var fields: [SetupField<TrackingMappingChanges>] {
        [.init("version", \.version), .init("mappings", \.savedMappings), .init("removedDefaults", \.savedRemovedDefaults)]
    }

    private var savedMappings: SetupArray<TrackingMapping> {
        get { mappings }
        set {
            mappings = newValue
            mappings.elements = TrackingMapping.separatingIDs(of: newValue.elements)
        }
    }

    private var savedRemovedDefaults: RemovedDefaults? {
        get { removedDefaults.isEmpty ? nil : removedDefaults }
        set { removedDefaults = newValue ?? RemovedDefaults() }
    }

    public init() {}

    public var isEmpty: Bool { mappings.isEmpty && removedDefaults.isEmpty && extras.isEmpty }

    /// The default rows of `mode` with the changes, then the rows added. A default row changed in a way this version
    /// cannot use, such as by a newer version, is left out
    public func mappings(for mode: TrackingMode) -> [TrackingMapping] {
        let removed = Set(removedDefaults.ids(for: mode)).union(unreadableDefaultIDs(for: mode))
        let rows = TrackingMapping.defaultMappings(for: mode).compactMap { row -> TrackingMapping? in
            guard let id = row.defaultID, !removed.contains(id) else { return nil }
            guard let change = change(of: id, in: mode) else { return row }
            return Self.usable(change, inheriting: row, in: mode)
        }
        return rows + mappings.elements.filter { $0.defaultID == nil && $0.entry(for: mode) != nil }
    }

    /// The default rows that resetting `mode` brings back. The ones whose changes this version cannot use stay out,
    /// as in ``mappings(for:)``, so that the default never runs in place of the change
    public func defaultMappings(for mode: TrackingMode) -> [TrackingMapping] {
        let unreadable = unreadableDefaultIDs(for: mode)
        return TrackingMapping.defaultMappings(for: mode).filter { row in
            guard let id = row.defaultID, !unreadable.contains(id) else { return false }
            guard let change = change(of: id, in: mode) else { return true }
            return Self.usable(change, inheriting: row, in: mode) != nil
        }
    }

    private func change(of defaultID: String, in mode: TrackingMode) -> TrackingMapping? {
        mappings.elements.first { $0.defaultID == defaultID && $0.isOnly(in: mode) }
    }

    /// The default rows of `mode` changed by rows this version cannot read at all, such as ones whose input settings
    /// need an unknown feature. Such a row still names the default row it changes
    private func unreadableDefaultIDs(for mode: TrackingMode) -> Set<String> {
        Set(mappings.unreadableElements.compactMap { json in
            guard case .object(let fields) = json, case .string(let id)? = fields["default"],
                  case .string(let modeName)? = fields["mode"], modeName == mode.setupKey else { return nil }
            return id
        })
    }

    /// Keeps the changes that make the default rows of `mode` into `rows`
    public mutating func update(_ rows: [TrackingMapping], for mode: TrackingMode) {
        let defaults = TrackingMapping.defaultMappings(for: mode)
        var changed = rows.filter { $0.defaultID == nil || $0.hasChanges }
        // Each row of the table takes the place of the one it was read from, so that a row of every mode keeps its
        // place among the rows of the other mode. Rows not in the table are kept as they were: the rows this version
        // cannot use, and the changes to the default rows it does not have or cannot use
        var elements: [TrackingMapping] = []
        var keptDefaultIDs: Set<String> = []
        for mapping in mappings.elements {
            if Self.isListed(mapping, in: mode, defaults: defaults) {
                if let index = changed.firstIndex(where: { $0.id == mapping.id }) {
                    elements.append(changed.remove(at: index))
                }
            } else {
                elements.append(mapping)
                if mapping.isOnly(in: mode), let id = mapping.defaultID {
                    keptDefaultIDs.insert(id)
                }
            }
        }
        mappings.elements = elements + changed

        // The default rows of another version that this one does not have stay removed
        let defaultIDs = defaults.compactMap(\.defaultID)
        let presentIDs = Set(rows.compactMap(\.defaultID)).union(keptDefaultIDs).union(unreadableDefaultIDs(for: mode))
        let removed = defaultIDs.filter { !presentIDs.contains($0) }
            + removedDefaults.ids(for: mode).filter { !defaultIDs.contains($0) }
        removedDefaults.set(removed, for: mode)
    }

    /// Whether ``mappings(for:)`` lists the saved row
    private static func isListed(_ mapping: TrackingMapping, in mode: TrackingMode, defaults: [TrackingMapping]) -> Bool {
        guard let id = mapping.defaultID else { return mapping.entry(for: mode) != nil }
        guard mapping.isOnly(in: mode), let row = defaults.first(where: { $0.defaultID == id }) else { return false }
        return usable(mapping, inheriting: row, in: mode) != nil
    }

    private static func usable(_ change: TrackingMapping, inheriting row: TrackingMapping, in mode: TrackingMode) -> TrackingMapping? {
        var change = change
        change.inherit(from: row)
        return change.entry(for: mode) == nil ? nil : change
    }
}

/// The IDs of the default rows removed, by mode. Elements that are not IDs and modes this version does not know,
/// which a newer version may write, are kept as they were. The value of a mode this version knows has to be a list,
/// as the removals could not be kept otherwise
private struct RemovedDefaults: Codable, Sendable, Equatable {
    private var modes: [String: SetupJSON] = [:]

    init() {}

    init(from decoder: any Decoder) throws {
        modes = try [String: SetupJSON](from: decoder)
        for mode in [TrackingMode.blendShape, .perfectSync] {
            guard let value = modes[mode.setupKey] else { continue }
            guard case .array = value else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "\(mode.setupKey) is not a list"))
            }
        }
    }

    func encode(to encoder: any Encoder) throws {
        try modes.encode(to: encoder)
    }

    var isEmpty: Bool { modes.isEmpty }

    func ids(for mode: TrackingMode) -> [String] {
        elements(for: mode).compactMap { if case .string(let id) = $0 { id } else { nil } }
    }

    mutating func set(_ ids: [String], for mode: TrackingMode) {
        let others = elements(for: mode).filter { if case .string = $0 { false } else { true } }
        let elements = ids.map(SetupJSON.string) + others
        modes[mode.setupKey] = elements.isEmpty ? nil : .array(elements)
    }

    private func elements(for mode: TrackingMode) -> [SetupJSON] {
        if case .array(let elements)? = modes[mode.setupKey] { elements } else { [] }
    }
}
