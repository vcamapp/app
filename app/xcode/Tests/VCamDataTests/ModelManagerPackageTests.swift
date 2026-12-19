import Foundation
import Synchronization
import Testing
@testable import VCamData

/// Adding a package file or a file of an import format to the library. The formats are global, so the tests run one at a time
@MainActor
@Suite(.serialized)
final class ModelManagerPackageTests {
    private let root: URL
    /// A GLB header that declares no more than the file holds
    private let model = Data("glTF".utf8) + Data([2, 0, 0, 0, 12, 0, 0, 0])

    init() throws {
        root = try makeTemporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test
    func aPackageIsExtractedInTheLibraryAndMovedIntoTheModel() async throws {
        let extracted = Recorder()
        let model = model
        let manager = ModelManager(models: [])
        let source = try makeSource()
        ModelManager.packageFormat = ModelPackageFormat(fileExtension: "vcamavatar") { _, directory in
            extracted.record(directory)
            let setup = directory.appending(path: "setup")
            try FileManager.default.createDirectory(at: setup, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: setup.appending(path: "driven-parts.json"))
            try model.write(to: directory.appending(path: "model.vrm"))
            return .init(
                modelURL: directory.appending(path: "model.vrm"), name: "\u{202E}mulP\u{7}\n", thumbnailURL: nil, setupURL: setup)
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
    }

    @Test
    func aFailedExtractionLeavesNothingInTheLibrary() async throws {
        let extracted = Recorder()
        let manager = ModelManager(models: [])
        let source = try makeSource()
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
    func aModelIsTakenOutOfAFileOfAnImportFormat() async throws {
        let model = model
        let manager = ModelManager(models: [])
        let source = try makeSource(named: "a.zip")
        ModelManager.importFormats = [ModelImportFormat(fileExtension: "zip") { _, directory in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try model.write(to: directory.appending(path: "Plum.vrm"))
            return .init(modelURL: directory.appending(path: "Plum.vrm"), name: "Plum", thumbnailURL: nil, setupURL: nil)
        }]
        defer { ModelManager.importFormats = [] }

        #expect(ModelManager.fileExtensions == ["vrm", "zip"])
        let item = try await manager.saveModel(from: source)
        defer { try? manager.deleteModel(item) }
        #expect(try Data(contentsOf: item.model.modelURL) == model)
        #expect(item.model.displayName == "Plum")
    }

    @Test
    func aReceivedNameKeepsOnlyWhatIsShown() throws {
        #expect(ModelManager.receivedName(" \u{2066}Plum\u{2069}\u{200F} ") == "Plum")
        #expect(ModelManager.receivedName("Pl\u{0}um\u{1B}[31m") == "Plum[31m")
        #expect(ModelManager.receivedName("\u{202A}\u{7}") == nil)
        #expect(ModelManager.receivedName(String(repeating: "あ", count: 101)) == String(repeating: "あ", count: 100))
        #expect(ModelManager.receivedName("Plum\u{200B}\u{FEFF}\u{2028}\u{E0041}") == "Plum")
        #expect(ModelManager.receivedName("👩\u{200D}💻") == "👩\u{200D}💻")
        let stacked = try #require(ModelManager.receivedName("a" + String(repeating: "\u{0301}", count: 5000)))
        #expect(stacked.unicodeScalars.count <= 400)
    }

    /// The renderer names the model it has loaded by its setup directory, before that model becomes the last loaded one
    @Test
    func aModelIsFoundByItsSetupDirectory() throws {
        let models = (0..<2).map { _ in
            let id = UUID()
            return Models.Model(id: id, name: id.uuidString, type: .vrm, createdAt: .now)
        }
        let manager = ModelManager(models: models, lastLoadedModelId: models[0].id)
        let directory = try #require(Models.setupDirectory(forModelAt: models[1].modelURL))

        #expect(manager.model(withSetupDirectory: directory)?.id == models[1].id)
        #expect(manager.model(withSetupDirectory: root) == nil)
    }

    private func makeSource(named name: String = "a.vcamavatar") throws -> URL {
        let source = root.appending(path: name)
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
