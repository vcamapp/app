#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import VCamEntity

/// The app's own mappings, kept as the changes from the default mappings so that later improvements to the defaults,
/// and the defaults a renderer overrides, still reach the user: the changes to each default row, by mode and the row's
/// ID, and the rows added. The default rows belong to one mode each, as they differ between the modes. An added row
/// without a mode works in every mode that has its input, as an avatar's row does
public struct TrackingMappingChanges: SetupFile {
    public static let fileName = "tracking-mapping-changes.json"
    public static let currentVersion = 1
    public var version = Self.currentVersion
    private var defaults = DefaultChanges()
    private var mappings = SetupArray<TrackingMapping>()
    public var extras: [String: SetupJSON] = [:]

    public static var fields: [SetupField<TrackingMappingChanges>] {
        [.init("version", \.version), .init("defaults", \.savedDefaults), .init("mappings", \.savedMappings)]
    }

    private var savedDefaults: DefaultChanges? {
        get { defaults.isEmpty ? nil : defaults }
        set { defaults = newValue ?? DefaultChanges() }
    }

    private var savedMappings: SetupArray<TrackingMapping>? {
        get { mappings.isEmpty ? nil : mappings }
        set {
            mappings = newValue ?? SetupArray()
            mappings.elements = TrackingMapping.separatingIDs(of: mappings.elements)
        }
    }

    public init() {}

    public var isEmpty: Bool { defaults.isEmpty && mappings.isEmpty && extras.isEmpty }

    /// The default rows of `mode` with the changes, then the rows added. A default row changed in a way this version
    /// cannot use, such as by a newer version, is left out, so that the default never runs in place of the change
    public func mappings(for mode: TrackingMode) -> [TrackingMapping] {
        let changes = defaults.changes(for: mode)
        let rows = TrackingMapping.defaultMappings(for: mode).compactMap { row -> TrackingMapping? in
            switch row.defaultID.flatMap({ changes[$0] }) {
            case nil: row
            case .changed(let change): Self.usable(change, inheriting: row, in: mode)
            case .removed, .unreadable: nil
            }
        }
        return rows + mappings.elements.filter { $0.entry(for: mode) != nil }
    }

    /// The default rows that resetting `mode` brings back. The ones whose changes this version cannot use stay out,
    /// as in ``mappings(for:)``
    public func defaultMappings(for mode: TrackingMode) -> [TrackingMapping] {
        let changes = defaults.changes(for: mode)
        return TrackingMapping.defaultMappings(for: mode).filter { row in
            guard let id = row.defaultID else { return false }
            return !Self.hides(changes[id], row: row, in: mode)
        }
    }

    /// Keeps the changes that make the default rows of `mode` into `rows`
    public mutating func update(_ rows: [TrackingMapping], for mode: TrackingMode) {
        var changes = defaults.changes(for: mode)
        // The changes to default rows this version does not have, and the ones it cannot use, stay as they were
        for row in TrackingMapping.defaultMappings(for: mode) {
            guard let id = row.defaultID, !Self.hides(changes[id], row: row, in: mode) else { continue }
            if let listed = rows.first(where: { $0.defaultID == id }) {
                changes[id] = listed.hasChanges ? .changed(listed) : nil
            } else if case .removed? = changes[id] {
                continue
            } else {
                changes[id] = .removed([:])
            }
        }
        defaults.set(changes, for: mode)

        // Each added row of the table takes the place of the one it was read from, so that a row of every mode keeps
        // its place among the rows of the other mode. The rows not in the table are kept as they were
        var added = rows.filter { $0.defaultID == nil }
        var elements: [TrackingMapping] = []
        for mapping in mappings.elements {
            guard mapping.entry(for: mode) != nil else {
                elements.append(mapping)
                continue
            }
            if let index = added.firstIndex(where: { $0.id == mapping.id }) {
                elements.append(added.remove(at: index))
            }
        }
        mappings.elements = elements + added
    }

    /// Whether the change keeps the default row out of the table without being a removal the user made
    private static func hides(_ change: DefaultChange?, row: TrackingMapping, in mode: TrackingMode) -> Bool {
        switch change {
        case nil, .removed: false
        case .changed(let change): usable(change, inheriting: row, in: mode) == nil
        case .unreadable: true
        }
    }

    private static func usable(_ change: TrackingMapping, inheriting row: TrackingMapping, in mode: TrackingMode) -> TrackingMapping? {
        var change = change
        change.inherit(from: row)
        return change.entry(for: mode) == nil ? nil : change
    }
}

/// What became of one default row. The mode and the row's ID are where the change is kept, so the change cannot name
/// another row or mode, nor be both a change and a removal
private enum DefaultChange: Sendable, Equatable {
    case changed(TrackingMapping)
    /// With the items a newer version added to the removal
    case removed([String: SetupJSON])
    /// One that this version cannot read, such as one that needs an unknown feature, written back as it was
    case unreadable(SetupJSON)

    private static let removedKey = "removed"

    init(_ json: SetupJSON, defaultID: String, mode: TrackingMode) {
        guard case .object(var fields) = json else {
            self = .unreadable(json)
            return
        }
        if let removed = fields.removeValue(forKey: Self.removedKey) {
            let needsFeatures = fields["requires"].map { $0 != .array([]) } ?? false
            self = removed == .bool(true) && !needsFeatures ? .removed(fields) : .unreadable(json)
            return
        }
        guard var change = try? json.decoded(as: TrackingMapping.self) else {
            self = .unreadable(json)
            return
        }
        change.makeChange(ofDefault: defaultID, in: mode)
        self = .changed(change)
    }

    /// The mode and the ID are left out, as where the change is kept names them
    func json() throws -> SetupJSON {
        switch self {
        case .changed(let mapping):
            guard case .object(var fields) = try SetupJSON(encoding: mapping) else { return .object([:]) }
            fields[TrackingMapping.modeKey] = nil
            return .object(fields)
        case .removed(let extras):
            return .object(extras.merging([Self.removedKey: .bool(true)]) { _, removed in removed })
        case .unreadable(let json):
            return json
        }
    }
}

/// The changes by mode and by the ID of the default row. The modes this version does not know, which a newer version
/// may write, are kept as they were. The value of a mode this version knows has to be an object, as its changes could
/// not be kept otherwise
private struct DefaultChanges: Codable, Sendable, Equatable {
    private var modes: [String: SetupJSON] = [:]
    private var changesByMode: [TrackingMode: [String: DefaultChange]] = [:]

    init() {}

    init(from decoder: any Decoder) throws {
        modes = try [String: SetupJSON](from: decoder)
        for mode in TrackingMode.setupModes {
            guard let value = modes.removeValue(forKey: mode.setupKey) else { continue }
            guard case .object(let changes) = value else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "\(mode.setupKey) is not an object"))
            }
            changesByMode[mode] = changes.reduce(into: [:]) { $0[$1.key] = DefaultChange($1.value, defaultID: $1.key, mode: mode) }
        }
    }

    func encode(to encoder: any Encoder) throws {
        var all = modes
        for (mode, changes) in changesByMode where !changes.isEmpty {
            all[mode.setupKey] = .object(try changes.mapValues { try $0.json() })
        }
        try all.encode(to: encoder)
    }

    var isEmpty: Bool { modes.isEmpty && changesByMode.values.allSatisfy(\.isEmpty) }

    func changes(for mode: TrackingMode) -> [String: DefaultChange] {
        changesByMode[mode] ?? [:]
    }

    mutating func set(_ changes: [String: DefaultChange], for mode: TrackingMode) {
        changesByMode[mode] = changes.isEmpty ? nil : changes
    }
}
