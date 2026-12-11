import Foundation
import Observation
import VCamEntity
import VCamLibrary

public enum ImportedMotionStoreError: Error {
    case motionNotFound
    case loadFailed
}

/// The imported motions, each kept with its settings in the motion library (`motions/library/<id>/`)
@MainActor
@Observable
public final class ImportedMotionStore {
    public private(set) var records: [ImportedMotionRecord] = []

    /// True when the motions could not be read. Writes are blocked so that what is stored is not overwritten with an empty state
    public private(set) var isLoadFailed = false

    private let library: LibraryStore<ImportedMotionSettings>
    private let legacy: LegacyImportedMotions

    /// - Parameter directory: Holds the library, and the manifest and files of the versions that kept the motions in one manifest
    public init(directory: URL = .motionsDirectory) {
        library = LibraryStore(
            root: directory,
            directoryName: "library",
            modelFileName: .fixed(Self.fileName),
            temporaryDirectory: FileManager.default.temporaryDirectory.appending(path: "VCamMotionLibrary")
        )
        legacy = LegacyImportedMotions(directory: directory)
        loadRecords()
    }

    private func loadRecords() {
        do {
            try moveLegacyMotionsIntoLibrary()
            guard let order = library.meta()?.order else { throw ImportedMotionStoreError.loadFailed }
            // A motion staged when the app quit before it was added has no settings, and listing removes it
            records = library.stored { $0.localizedStandardCompare($1) == .orderedAscending }
                .sorted(byStoredOrder: order, id: \.id, unlistedFirst: false) {
                    $0.settings.displayName.localizedStandardCompare($1.settings.displayName) == .orderedAscending
                }
                .compactMap { item in UUID(uuidString: item.id).map { item.settings.record(id: $0) } }
            isLoadFailed = false
        } catch {
            records = []
            isLoadFailed = true
        }
    }

    /// The versions that kept the motions in one manifest still read it after going back to them, so it and its files stay.
    /// The library's meta is written last and marks the move as done
    private func moveLegacyMotionsIntoLibrary() throws {
        guard !FileManager.default.fileExists(at: library.metaURL), let motions = try legacy.motions() else { return }
        for record in motions where !FileManager.default.fileExists(at: library.settingsURL(of: Self.key(record.id))) {
            let id = Self.key(record.id)
            library.remove(id: id)
            let source = legacy.fileURL(id: record.id)
            try library.store(settings: ImportedMotionSettings(record), as: id) { destination in
                guard FileManager.default.fileExists(at: source) else { return }
                try FileManager.default.copyItem(at: source, to: destination)
            }
        }
        var meta = LibraryMeta()
        meta.order = motions.map { Self.key($0.id) }
        try LibraryJSON.write(meta, to: library.metaURL)
    }

    public func record(id: UUID) -> ImportedMotionRecord? {
        records.find(byId: id)
    }

    public func fileURL(for record: ImportedMotionRecord) -> URL {
        fileURL(id: record.id)
    }

    private func fileURL(id: UUID) -> URL {
        library.directory(of: Self.key(id)).appending(path: Self.fileName)
    }

    /// Add it with addRecord only after the registration succeeds
    public func stageMotionFile(from sourceURL: URL, id: UUID) async throws -> URL {
        let destinationURL = fileURL(id: id)
        try await Self.copyFile(from: sourceURL, to: destinationURL)
        return destinationURL
    }

    public func stageMotionFile(data: Data, id: UUID) async throws -> URL {
        let destinationURL = fileURL(id: id)
        try await Self.writeFile(data, to: destinationURL)
        return destinationURL
    }

    /// Runs off the main actor so that large files do not block the UI
    @concurrent
    private nonisolated static func copyFile(from sourceURL: URL, to destinationURL: URL) async throws {
        try FileManager.default.createDirectoryIfNeeded(at: destinationURL.deletingLastPathComponent())
        if FileManager.default.fileExists(at: destinationURL) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
    }

    @concurrent
    private nonisolated static func writeFile(_ data: Data, to destinationURL: URL) async throws {
        try FileManager.default.createDirectoryIfNeeded(at: destinationURL.deletingLastPathComponent())
        try data.write(to: destinationURL, options: .atomic)
    }

    public func discardStagedFile(id: UUID) {
        library.remove(id: Self.key(id))
    }

    private static let fileName = "model.vrma"

    /// The motion's identifier in the library. Lowercase, as it names a directory
    private static func key(_ id: UUID) -> String {
        id.uuidString.lowercased()
    }

    public func addRecord(_ record: ImportedMotionRecord) throws {
        try update { records in
            try library.save(ImportedMotionSettings(record), for: Self.key(record.id))
            records.remove(byId: record.id)
            records.append(record)
        }
        saveOrder()
    }

    /// Updates all the settings with a single write to avoid partial saves
    public func updateSettings(id: UUID, displayName: String, translationAxes: TranslationAxisMask, isLoop: Bool, isPose: Bool) throws {
        try updateRecord(id: id) {
            $0.displayName = displayName
            $0.translationAxes = translationAxes
            $0.isLoop = isLoop
            $0.isPose = isPose
        }
    }

    public func updateLoop(id: UUID, isLoop: Bool) throws {
        try updateRecord(id: id) { $0.isLoop = isLoop }
    }

    public func updatePose(id: UUID, isPose: Bool) throws {
        try updateRecord(id: id) { $0.isPose = isPose }
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) throws {
        try update { records in
            records.move(fromOffsets: source, toOffset: destination)
        }
        saveOrder()
    }

    public func remove(id: UUID) throws {
        guard record(id: id) != nil else { return }
        try update { records in
            records.remove(byId: id)
        }
        library.remove(id: Self.key(id))
        library.removeFromOrder(Self.key(id))
    }

    private func updateRecord(id: UUID, _ transform: (inout ImportedMotionRecord) -> Void) throws {
        try update { records in
            guard let index = records.index(ofId: id) else {
                throw ImportedMotionStoreError.motionNotFound
            }
            transform(&records[index])
            try library.save(ImportedMotionSettings(records[index]), for: Self.key(id))
        }
    }

    /// Keeps records unchanged when saving fails
    private func update(_ transform: (inout [ImportedMotionRecord]) throws -> Void) throws {
        if isLoadFailed {
            // Retry loading to recover from transient failures; if it still fails, skip writing to protect what is stored
            loadRecords()
            if isLoadFailed {
                throw ImportedMotionStoreError.loadFailed
            }
        }
        var newRecords = records
        try transform(&newRecords)
        records = newRecords
    }

    private func saveOrder() {
        library.setOrder(records.map { Self.key($0.id) })
    }
}

/// A motion's settings in the library (`<id>/settings.json`)
private struct ImportedMotionSettings: LibrarySettings {
    enum Kind: String, Codable {
        /// A still pose: the head, hands and fingers keep following tracking on top of it
        case pose
        case motion
    }

    static let currentVersion = 1

    var version = Self.currentVersion
    var displayName: String
    var kind: Kind
    var isLoop = false
    var translationAxes = TranslationAxisMask.all

    init(_ record: ImportedMotionRecord) {
        displayName = record.displayName
        kind = record.isPose ? .pose : .motion
        isLoop = record.isLoop
        translationAxes = record.translationAxes
    }

    /// A motion without a name or of a kind this version does not know cannot be read. The rest default when missing
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        displayName = try container.decode(String.self, forKey: .displayName)
        kind = try container.decode(Kind.self, forKey: .kind)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? version
        isLoop = try container.decodeIfPresent(Bool.self, forKey: .isLoop) ?? isLoop
        translationAxes = try container.decodeIfPresent(TranslationAxisMask.self, forKey: .translationAxes) ?? translationAxes
    }

    func record(id: UUID) -> ImportedMotionRecord {
        ImportedMotionRecord(
            id: id, displayName: displayName, translationAxes: translationAxes, isLoop: isLoop, isPose: kind == .pose)
    }
}

/// The motions of the versions that kept them in one manifest (`manifest.json`) with their files side by side (`files/<UUID>.vrma`)
private struct LegacyImportedMotions {
    private struct Manifest: Decodable {
        static let currentSchemaVersion = 1

        var schemaVersion: Int
        var motions: [ImportedMotionRecord]
    }

    let directory: URL

    /// nil when there is no manifest. Throws for one that is broken or was written by a newer version of that form
    func motions() throws -> [ImportedMotionRecord]? {
        let url = directory.appending(path: "manifest.json")
        guard FileManager.default.fileExists(at: url) else { return nil }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
        guard manifest.schemaVersion <= Manifest.currentSchemaVersion else {
            throw ImportedMotionStoreError.loadFailed
        }
        return manifest.motions
    }

    func fileURL(id: UUID) -> URL {
        directory.appending(path: "files").appending(path: "\(id.uuidString).vrma")
    }
}
