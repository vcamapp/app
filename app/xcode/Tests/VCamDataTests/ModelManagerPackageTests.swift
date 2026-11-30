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
        let lineageId = UUID()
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
                lineageId: lineageId)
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
        #expect(try ModelManager.lineageId(of: item.model) == lineageId)

        let copy = try await manager.duplicateModel(item)
        defer { try? manager.deleteModel(copy) }
        let copyId = try #require(try ModelManager.lineageId(of: copy.model))
        #expect(copyId != lineageId)
        #expect(try ModelManager.lineageId(of: copy.model) == copyId)
        #expect(FileManager.default.fileExists(at: copy.model.rootURL.appending(path: ModelDetails.fileName)))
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

    @Test
    func aModelOfANewerVersionKeepsItsDetailsAndExportsWithoutALineage() throws {
        let model = Models.Model(name: UUID().uuidString, type: .vrm)
        try FileManager.default.createDirectory(at: model.rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: model.rootURL) }
        let file = Data(#"{"version":2,"lineageId":"6F9619FF-8B86-D011-B42D-00C04FC964FF"}"#.utf8)
        let url = model.rootURL.appending(path: ModelDetails.fileName)
        try file.write(to: url)

        #expect(try ModelManager.lineageId(of: model) == nil)
        #expect(try Data(contentsOf: url) == file)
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
