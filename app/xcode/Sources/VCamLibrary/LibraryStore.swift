#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A library file that carries its version (`<id>/settings.json` and `meta.json`). Adding a property keeps the version,
/// and a missing one is read as its default. `currentVersion` goes up for a change older apps must not read:
/// a file with a newer version is not read (`LibraryJSON.read`)
public protocol LibraryVersioned: Codable, Sendable {
    /// The version of the form that is written
    static var currentVersion: Int { get }
    var version: Int { get }
}

/// The settings of one item in a library (`<id>/settings.json`)
public protocol LibrarySettings: LibraryVersioned {
    /// The name shown in a list, which is sorted by it
    var displayName: String { get set }
}

/// What a library remembers across its items (`<directoryName>/meta.json`)
public struct LibraryMeta: LibraryVersioned, Equatable {
    public static let currentVersion = 1

    public var version = Self.currentVersion
    /// The identifiers in the order the user arranged them. Written only once arranged, and removed items are dropped
    public var order: [String] = []

    public init() {}
}

extension LibraryMeta {
    private enum CodingKeys: String, CodingKey {
        case version, order
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? version
        order = try container.decodeIfPresent([String].self, forKey: .order) ?? order
    }
}

/// Where one kind of library item is kept (`root`/<directoryName>/<id>/).
/// Each item has a directory with its model and `settings.json`, and is removed as a whole.
/// The identifier is a UUID given on import (`LibraryID`), and the file name is kept in the settings as a name
public struct LibraryStore<Settings: LibrarySettings>: Sendable {
    public enum ModelFileName: Sendable {
        case fixed(String)
        /// For a library whose format depends on the settings, so getting the URL from an identifier reads the settings.
        /// nil for an item whose model is kept elsewhere
        case fromSettings(@Sendable (Settings) -> String?)
    }

    public let directoryName: String
    public let modelFileName: ModelFileName
    public let thumbnailFileName: String
    private let root: URL
    /// Where an item is put together before it moves into the library. Somewhere the system clears while unused
    private let temporaryDirectory: URL
    /// Keeps a file that can be made again, such as a thumbnail, out of backups
    private let excludeFromBackup: @Sendable (URL) -> Void

    public init(
        root: URL,
        directoryName: String,
        modelFileName: ModelFileName,
        thumbnailFileName: String = "thumbnail.png",
        temporaryDirectory: URL,
        excludeFromBackup: @escaping @Sendable (URL) -> Void = { _ in }
    ) {
        self.root = root
        self.directoryName = directoryName
        self.modelFileName = modelFileName
        self.thumbnailFileName = thumbnailFileName
        self.temporaryDirectory = temporaryDirectory
        self.excludeFromBackup = excludeFromBackup
    }

    public var directory: URL {
        root.appending(path: directoryName, directoryHint: .isDirectory)
    }

    public func directory(of id: String) -> URL {
        directory.appending(path: id, directoryHint: .isDirectory)
    }

    /// The model file. nil for an item whose model is kept elsewhere or whose settings cannot be read
    public func url(of id: String) -> URL? {
        switch modelFileName {
        case .fixed(let name):
            directory(of: id).appending(path: name)
        case .fromSettings:
            settings(of: id).flatMap { url(of: id, settings: $0) }
        }
    }

    public func url(of id: String, settings: Settings) -> URL? {
        modelFileName(for: settings).map { directory(of: id).appending(path: $0) }
    }

    private func modelFileName(for settings: Settings) -> String? {
        switch modelFileName {
        case .fixed(let name):
            name
        case .fromSettings(let name):
            name(settings)
        }
    }

    /// The stored items and their settings, sorted by name with `areInIncreasingOrder`. An item whose settings cannot be
    /// read (broken, or written by a newer app) is left out and its files are not touched. A directory without settings
    /// is what an import left when the app quit halfway, so it is removed
    public func stored(
        byName areInIncreasingOrder: (String, String) -> Bool
    ) -> [(id: String, settings: Settings)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter(LibraryID.isValid)
            .compactMap { id -> (id: String, settings: Settings)? in
                guard FileManager.default.fileExists(atPath: settingsURL(of: id).path) else {
                    try? FileManager.default.removeItem(at: directory(of: id))
                    return nil
                }
                return settings(of: id).map { (id: id, settings: $0) }
            }
            .sorted { areInIncreasingOrder($0.settings.displayName, $1.settings.displayName) }
    }

    public func isStored(id: String) -> Bool {
        LibraryID.isValid(id) && settings(of: id) != nil
    }

    /// Puts the model in with `write` and the settings next to it, then moves them into the library as a new directory.
    /// They are put together in the temporary directory first, so that quitting halfway leaves nothing in the library
    /// - Parameters:
    ///   - id: The identifier, for an item that is already known by one
    ///   - write: Receives where to write the model. Not called for an item whose model is kept elsewhere
    /// - Returns: The identifier
    @discardableResult
    public func store(
        settings: Settings, as id: String = LibraryID.make(), write: (URL) throws -> Void = { _ in }
    ) throws -> String {
        let staging = temporaryDirectory.appending(path: id, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            if let name = modelFileName(for: settings) {
                try write(staging.appending(path: name))
            }
            try LibraryJSON.write(settings, to: staging.appending(path: LibraryJSON.settingsFileName))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: staging, to: directory(of: id))
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        return id
    }

    public func remove(id: String) {
        try? FileManager.default.removeItem(at: directory(of: id))
    }

    /// nil for an item that is not stored and for settings that cannot be read (broken, or written by a newer app).
    /// A caller that gets nil must not write, so that unreadable settings are not replaced with defaults
    public func settings(of id: String) -> Settings? {
        LibraryJSON.read(Settings.self, at: settingsURL(of: id))
    }

    public func save(_ settings: Settings, for id: String) throws {
        try LibraryJSON.write(settings, to: settingsURL(of: id))
    }

    /// Settings that cannot be read are not overwritten
    /// - Returns: Whether the item was renamed
    @discardableResult
    public func rename(id: String, to name: String) throws -> Bool {
        guard var settings = settings(of: id) else { return false }
        settings.displayName = name
        try save(settings, for: id)
        return true
    }

    public func displayName(of id: String) -> String {
        settings(of: id)?.displayName ?? ""
    }

    public func settingsURL(of id: String) -> URL {
        directory(of: id).appending(path: LibraryJSON.settingsFileName)
    }

    // MARK: - Thumbnail

    public func thumbnailURL(of id: String) -> URL {
        directory(of: id).appending(path: thumbnailFileName)
    }

    public func storeThumbnail(_ data: Data, for id: String) throws {
        let url = thumbnailURL(of: id)
        try data.write(to: url)
        excludeFromBackup(url)
    }

    // MARK: - Meta

    public var metaURL: URL {
        directory.appending(path: LibraryJSON.metaFileName)
    }

    /// The default while there is no file yet. nil when the file cannot be read (broken, or written by a newer app),
    /// and a caller that gets nil must not write
    public func meta() -> LibraryMeta? {
        guard FileManager.default.fileExists(atPath: metaURL.path) else { return LibraryMeta() }
        return LibraryJSON.read(LibraryMeta.self, at: metaURL)
    }

    /// Reads the meta, changes it with `change` and writes it when it changed. Writing a whole copy kept per property
    /// would undo the other properties' changes, so this is the only place that writes
    public func updateMeta(_ change: (inout LibraryMeta) -> Void) {
        guard let meta = meta() else { return }
        var changed = meta
        change(&changed)
        guard changed != meta else { return }
        try? LibraryJSON.write(changed, to: metaURL)
    }

    /// Empty, which means the default order, when the meta cannot be read
    public var order: [String] {
        meta()?.order ?? []
    }

    public func setOrder(_ order: [String]) {
        updateMeta { $0.order = order }
    }

    public func removeFromOrder(_ id: String) {
        updateMeta { $0.order.removeAll { $0 == id } }
    }
}
