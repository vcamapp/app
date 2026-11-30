#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import VCamEntity

/// The app's own mappings, kept as the changes from the default mappings so that later improvements to the defaults,
/// and the defaults a renderer overrides, still reach the user: the changes to each default row, by mode and the row's
/// ID, and the rows added. The default rows belong to one mode each, as they differ between the modes, and so does
/// each row added. A file holding anything this version cannot use cannot be read at all
public struct TrackingMappingChanges: SetupFile {
    public static let fileName = "tracking-mapping-changes.json"
    public static let currentVersion = 1
    public var version = Self.currentVersion
    private var defaults = DefaultChanges()
    private var mappings = AddedMappings()
    public var extras: [String: SetupJSON] = [:]

    public static var fields: [SetupField<TrackingMappingChanges>] {
        [.init("version", \.version), .init("defaults", \.savedDefaults), .init("mappings", \.savedMappings)]
    }

    private var savedDefaults: DefaultChanges? {
        get { defaults.isEmpty ? nil : defaults }
        set { defaults = newValue ?? DefaultChanges() }
    }

    private var savedMappings: AddedMappings? {
        get { mappings.rows.isEmpty ? nil : mappings }
        set { mappings = newValue ?? AddedMappings() }
    }

    public init() {}

    public var isEmpty: Bool { defaults.isEmpty && mappings.rows.isEmpty && extras.isEmpty }

    /// The default rows of `mode` with the changes, then the rows added
    public func mappings(for mode: TrackingMode) -> [TrackingMapping] {
        let changes = defaults.changes(for: mode)
        let rows = TrackingMapping.defaultMappings(for: mode).compactMap { row -> TrackingMapping? in
            switch row.defaultID.flatMap({ changes[$0] }) {
            case nil: row
            case .changed(let change): change
            case .removed: nil
            }
        }
        return rows + mappings.rows.filter { $0.applies(in: mode) }
    }

    /// Keeps the changes that make the default rows of `mode` into `rows`
    public mutating func update(_ rows: [TrackingMapping], for mode: TrackingMode) {
        var changes: [String: DefaultChange] = [:]
        for id in TrackingMapping.defaultMappings(for: mode).compactMap(\.defaultID) {
            if let listed = rows.first(where: { $0.defaultID == id }) {
                changes[id] = listed.hasChanges ? .changed(listed) : nil
            } else {
                changes[id] = .removed
            }
        }
        defaults.set(changes, for: mode)
        mappings.rows = mappings.rows.filter { !$0.applies(in: mode) } + rows.filter { $0.defaultID == nil }
    }
}

private func unusable(_ codingPath: [any CodingKey], _ reason: String) -> DecodingError {
    .dataCorrupted(.init(codingPath: codingPath, debugDescription: reason))
}

/// What became of one default row. The mode and the row's ID are where the change is kept, so the change cannot name
/// another row or mode, nor be both a change and a removal
private enum DefaultChange: Sendable, Equatable {
    case changed(TrackingMapping)
    case removed

    private static let removedKey = "removed"

    init(_ json: SetupJSON, defaultID: String, mode: TrackingMode, codingPath: [any CodingKey]) throws {
        let reason = "The change of \(defaultID) in \(mode.setupKey) cannot be used"
        guard case .object(let fields) = json,
              let defaultRow = TrackingMapping.defaultMappings(for: mode).first(where: { $0.defaultID == defaultID }) else {
            throw unusable(codingPath, reason)
        }
        if fields[Self.removedKey] != nil {
            guard fields == [Self.removedKey: .bool(true)] else { throw unusable(codingPath, reason) }
            self = .removed
            return
        }
        var change = try json.decoded(as: TrackingMapping.self)
        change.makeChange(of: defaultRow, leavesOutSource: fields["source"] == nil)
        guard change.entry(for: mode) != nil else { throw unusable(codingPath, reason) }
        self = .changed(change)
    }

    /// The mode and the ID are left out, as where the change is kept names them
    func json() throws -> SetupJSON {
        switch self {
        case .changed(let mapping):
            guard case .object(var fields) = try SetupJSON(encoding: mapping) else { return .object([:]) }
            fields[TrackingMapping.modeKey] = nil
            return .object(fields)
        case .removed:
            return .object([Self.removedKey: .bool(true)])
        }
    }
}

/// The changes by mode and by the ID of the default row
private struct DefaultChanges: Codable, Sendable, Equatable {
    private var changesByMode: [TrackingMode: [String: DefaultChange]] = [:]

    init() {}

    init(from decoder: any Decoder) throws {
        for (key, changes) in try [String: [String: SetupJSON]](from: decoder) {
            guard let mode = TrackingMode(setupKey: key) else { throw unusable(decoder.codingPath, "Unknown mode \(key)") }
            changesByMode[mode] = try changes.reduce(into: [:]) {
                $0[$1.key] = try DefaultChange($1.value, defaultID: $1.key, mode: mode, codingPath: decoder.codingPath)
            }
        }
    }

    func encode(to encoder: any Encoder) throws {
        var all: [String: SetupJSON] = [:]
        for (mode, changes) in changesByMode {
            all[mode.setupKey] = .object(try changes.mapValues { try $0.json() })
        }
        try all.encode(to: encoder)
    }

    var isEmpty: Bool { changesByMode.isEmpty }

    func changes(for mode: TrackingMode) -> [String: DefaultChange] {
        changesByMode[mode] ?? [:]
    }

    mutating func set(_ changes: [String: DefaultChange], for mode: TrackingMode) {
        changesByMode[mode] = changes.isEmpty ? nil : changes
    }
}

/// The rows added, each of one mode in which it works
private struct AddedMappings: Codable, Sendable, Equatable {
    var rows: [TrackingMapping] = []

    init() {}

    init(from decoder: any Decoder) throws {
        rows = try [TrackingMapping](from: decoder)
        for row in rows {
            guard let mode = row.mode, row.entry(for: mode) != nil else {
                throw unusable(decoder.codingPath, "The row \(row.id) cannot be used")
            }
        }
    }

    func encode(to encoder: any Encoder) throws {
        try rows.encode(to: encoder)
    }
}
