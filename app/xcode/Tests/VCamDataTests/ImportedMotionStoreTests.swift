import Foundation
import Testing
import VCamEntity
@testable import VCamData

@MainActor
@Suite
struct ImportedMotionStoreTests {
    private func makeSourceFile(in directory: URL) throws -> URL {
        let url = directory.appending(path: "source.vrma")
        try Data("vrma".utf8).write(to: url)
        return url
    }

    @Test
    func importPersistsAndRestores() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedMotionStore(directory: directory)
        let sourceURL = try makeSourceFile(in: directory)
        let id = UUID()
        let fileURL = try await store.stageMotionFile(from: sourceURL, id: id)
        #expect(FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)))

        let record = ImportedMotionRecord(
            id: id,
            displayName: "Dance",
            translationAxes: [.x, .z],
            isLoop: true
        )
        try store.addRecord(record)

        let restored = ImportedMotionStore(directory: directory)
        #expect(restored.records.count == 1)
        let restoredRecord = try #require(restored.records.first)
        #expect(restoredRecord.id == id)
        #expect(restoredRecord.displayName == "Dance")
        #expect(restoredRecord.translationAxes == [.x, .z])
        #expect(restoredRecord.isLoop == true)
    }

    /// Converted motions are staged from memory at the same place as copied ones
    @Test
    func stagedDataIsWrittenAsTheMotionFile() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedMotionStore(directory: directory)
        let record = ImportedMotionRecord(displayName: "Dance")
        let fileURL = try await store.stageMotionFile(data: Data("converted".utf8), id: record.id)
        #expect(fileURL == store.fileURL(for: record))
        #expect(try Data(contentsOf: fileURL) == Data("converted".utf8))
    }

    @Test
    func settingsUpdatesPersistAndKeepTheID() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedMotionStore(directory: directory)
        let record = ImportedMotionRecord(displayName: "Old", translationAxes: .all, isLoop: false)
        try store.addRecord(record)
        try store.updateLoop(id: record.id, isLoop: true)
        try store.updateSettings(id: record.id, displayName: "New", translationAxes: [.y], isLoop: true, isPose: true)

        let restored = ImportedMotionStore(directory: directory)
        let restoredRecord = try #require(restored.records.first)
        #expect(restoredRecord.id == record.id)
        #expect(restoredRecord.displayName == "New")
        #expect(restoredRecord.isLoop == true)
        #expect(restoredRecord.isPose == true)
        #expect(restoredRecord.translationAxes == [.y])
    }

    @Test
    func movePersistsOrder() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedMotionStore(directory: directory)
        let records = ["A", "B", "C"].map { ImportedMotionRecord(displayName: $0) }
        for record in records {
            try store.addRecord(record)
        }

        try store.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(store.records.map(\.displayName) == ["B", "C", "A"])

        let restored = ImportedMotionStore(directory: directory)
        #expect(restored.records.map(\.displayName) == ["B", "C", "A"])
    }

    @Test
    func removeDeletesRecordAndFile() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedMotionStore(directory: directory)
        let sourceURL = try makeSourceFile(in: directory)
        let id = UUID()
        let fileURL = try await store.stageMotionFile(from: sourceURL, id: id)
        let record = ImportedMotionRecord(id: id, displayName: "Dance")
        try store.addRecord(record)

        try store.remove(id: id)
        #expect(store.records.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)))
    }

    @Test
    func saveFailureKeepsRecords() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        // Make saving fail by placing the library under a file
        let file = directory.appending(path: "file")
        try Data().write(to: file)
        let store = ImportedMotionStore(directory: file)
        #expect(throws: (any Error).self) {
            try store.addRecord(ImportedMotionRecord(displayName: "Dance"))
        }
        #expect(store.records.isEmpty)
    }

    @Test
    func aMotionStagedButNeverAddedIsRemovedOnTheNextLoad() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedMotionStore(directory: directory)
        let sourceURL = try makeSourceFile(in: directory)
        let record = ImportedMotionRecord(displayName: "Dance")
        let fileURL = try await store.stageMotionFile(from: sourceURL, id: record.id)
        try store.addRecord(record)
        let orphanURL = try await store.stageMotionFile(from: sourceURL, id: UUID())

        let restored = ImportedMotionStore(directory: directory)
        #expect(restored.records == [record])
        #expect(FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: orphanURL.path(percentEncoded: false)))
    }

    @Test
    func aMotionOfAKindThisVersionDoesNotKnowIsLeftAsItIs() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = ImportedMotionStore(directory: directory)
        let record = ImportedMotionRecord(displayName: "Dance")
        try store.addRecord(record)
        let settingsURL = store.fileURL(for: record).deletingLastPathComponent().appending(path: "settings.json")
        let newer = Data(#"{"version": 1, "displayName": "Dance", "kind": "sequence"}"#.utf8)
        try newer.write(to: settingsURL)

        let restored = ImportedMotionStore(directory: directory)
        #expect(restored.records.isEmpty)
        #expect(!restored.isLoadFailed)
        #expect(try Data(contentsOf: settingsURL) == newer)
    }

    // MARK: - Motions kept in one manifest by earlier versions

    private func writeLegacyManifest(_ json: String, in directory: URL) throws -> URL {
        let url = directory.appending(path: "manifest.json")
        try Data(json.utf8).write(to: url)
        return url
    }

    @Test
    func motionsOfTheManifestMoveIntoTheLibraryAndStayWhereTheyWere() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = UUID()
        let second = UUID()
        let manifest = """
            {"schemaVersion": 1, "motions": [
                {"id": "\(second.uuidString)", "displayName": "Wave", "translationAxes": 5, "isLoop": true},
                {"id": "\(first.uuidString)", "displayName": "Bow", "translationAxes": 7, "isPose": true}
            ]}
            """
        let manifestURL = try writeLegacyManifest(manifest, in: directory)
        let legacyFile = directory.appending(path: "files").appending(path: "\(second.uuidString).vrma")
        try FileManager.default.createDirectory(at: legacyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("wave".utf8).write(to: legacyFile)

        let store = ImportedMotionStore(directory: directory)
        #expect(!store.isLoadFailed)
        #expect(store.records == [
            ImportedMotionRecord(id: second, displayName: "Wave", translationAxes: [.x, .z], isLoop: true),
            ImportedMotionRecord(id: first, displayName: "Bow", isPose: true),
        ])
        #expect(try Data(contentsOf: store.fileURL(for: store.records[0])) == Data("wave".utf8))
        #expect(try Data(contentsOf: manifestURL) == Data(manifest.utf8))
        #expect(try Data(contentsOf: legacyFile) == Data("wave".utf8))

        // What changes afterwards is not brought back from the manifest
        try store.remove(id: second)
        #expect(ImportedMotionStore(directory: directory).records.map(\.id) == [first])
    }

    @Test
    func brokenManifestBlocksWrites() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let manifestURL = try writeLegacyManifest("broken json", in: directory)

        let store = ImportedMotionStore(directory: directory)
        #expect(store.isLoadFailed)
        #expect(store.records.isEmpty)

        #expect(throws: ImportedMotionStoreError.loadFailed) {
            try store.addRecord(ImportedMotionRecord(displayName: "Dance"))
        }
        // The motions of the manifest must not be lost by starting an empty library
        #expect(try Data(contentsOf: manifestURL) == Data("broken json".utf8))
        #expect(ImportedMotionStore(directory: directory).isLoadFailed)
    }

    @Test
    func newerSchemaVersionBlocksWrites() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        _ = try writeLegacyManifest(#"{"schemaVersion": 99, "motions": []}"#, in: directory)

        let store = ImportedMotionStore(directory: directory)
        #expect(store.isLoadFailed)
        #expect(throws: ImportedMotionStoreError.loadFailed) {
            try store.addRecord(ImportedMotionRecord(displayName: "Dance"))
        }
    }

    @Test
    func brokenManifestRecoversAfterReload() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let manifestURL = try writeLegacyManifest("broken json", in: directory)

        let store = ImportedMotionStore(directory: directory)
        #expect(store.isLoadFailed)

        // Writes succeed after the manifest becomes loadable again
        try Data(#"{"schemaVersion": 1, "motions": []}"#.utf8).write(to: manifestURL)
        try store.addRecord(ImportedMotionRecord(displayName: "Dance"))
        #expect(!store.isLoadFailed)
        #expect(store.records.count == 1)
    }

    @Test
    func aLibraryMetaFromANewerVersionBlocksWrites() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let metaURL = directory.appending(path: "library").appending(path: "meta.json")
        try FileManager.default.createDirectory(at: metaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let newer = Data(#"{"version": 99, "order": []}"#.utf8)
        try newer.write(to: metaURL)

        let store = ImportedMotionStore(directory: directory)
        #expect(store.isLoadFailed)
        #expect(throws: ImportedMotionStoreError.loadFailed) {
            try store.addRecord(ImportedMotionRecord(displayName: "Dance"))
        }
        #expect(try Data(contentsOf: metaURL) == newer)
    }
}
