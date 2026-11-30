import Foundation
import Synchronization
import Testing
@testable import VCamData

/// Adding a package file to the library. The package format is global, so the tests run one at a time
@MainActor
@Suite(.serialized)
struct ModelManagerPackageTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    /// A GLB header that declares no more than the file holds
    private let model = Data("glTF".utf8) + Data([2, 0, 0, 0, 12, 0, 0, 0])

    @Test
    func aPackageIsExtractedInTheLibraryAndMovedIntoTheModel() async throws {
        let avatarId = UUID()
        let extracted = Recorder()
        let model = model
        let manager = ModelManager(models: [])
        let source = try makeSource()
        defer { try? FileManager.default.removeItem(at: root) }
        ModelManager.packageFormat = ModelPackageFormat(fileExtension: "vcamavatar") { _, directory in
            extracted.record(directory)
            let setup = directory.appending(path: "setup")
            try FileManager.default.createDirectory(at: setup, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: setup.appending(path: "driven-parts.json"))
            try model.write(to: directory.appending(path: "model.vrm"))
            return .init(
                modelURL: directory.appending(path: "model.vrm"), name: "\u{202E}mulP\u{7}\n", thumbnailURL: nil, setupURL: setup,
                avatarId: avatarId)
        } write: { _, _ in }
        defer { ModelManager.packageFormat = nil }

        let item = try await manager.saveModel(from: source)
        defer { try? manager.deleteModel(item) }
        let directory = try #require(extracted.url)
        #expect(directory.deletingLastPathComponent().standardizedFileURL.pathComponents == Models.modelsDirectory.standardizedFileURL.pathComponents)
        #expect(directory.lastPathComponent.hasPrefix(Models.stagingPrefix))
        #expect(!FileManager.default.fileExists(at: directory))
        #expect(try Data(contentsOf: item.model.modelURL) == model)
        #expect(FileManager.default.fileExists(at: item.model.setupURL.appending(path: "driven-parts.json")))
        #expect(item.model.displayName == "mulP")
        #expect(try ModelManager.avatarId(of: item.model) == avatarId)

        let copy = try await manager.duplicateModel(item)
        defer { try? manager.deleteModel(copy) }
        let copyId = try ModelManager.avatarId(of: copy.model)
        #expect(copyId != avatarId)
        #expect(try ModelManager.avatarId(of: copy.model) == copyId)
    }

    @Test
    func aFailedExtractionLeavesNothingInTheLibrary() async throws {
        let extracted = Recorder()
        let manager = ModelManager(models: [])
        let source = try makeSource()
        defer { try? FileManager.default.removeItem(at: root) }
        ModelManager.packageFormat = ModelPackageFormat(fileExtension: "vcamavatar") { _, directory in
            extracted.record(directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(count: 1024).write(to: directory.appending(path: "model.vrm"))
            throw ModelManagerError.invalidPackageFile
        } write: { _, _ in }
        defer { ModelManager.packageFormat = nil }

        await #expect(throws: ModelManagerError.invalidPackageFile) { try await manager.saveModel(from: source) }
        #expect(!FileManager.default.fileExists(at: try #require(extracted.url)))
        #expect(manager.modelItems.isEmpty)
    }

    @Test
    func aReceivedNameKeepsOnlyWhatIsShown() {
        #expect(ModelManager.receivedName(" \u{2066}Plum\u{2069}\u{200F} ") == "Plum")
        #expect(ModelManager.receivedName("Pl\u{0}um\u{1B}[31m") == "Plum[31m")
        #expect(ModelManager.receivedName("\u{202A}\u{7}") == nil)
        #expect(ModelManager.receivedName(String(repeating: "あ", count: 101)) == String(repeating: "あ", count: 100))
    }

    private func makeSource() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appending(path: "a.vcamavatar")
        try Data().write(to: source)
        return source
    }
}

private final class Recorder: Sendable {
    private let value = Mutex<URL?>(nil)

    var url: URL? { value.withLock { $0 } }

    func record(_ url: URL) {
        value.withLock { $0 = url }
    }
}
