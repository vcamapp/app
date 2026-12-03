import Foundation
import Testing
import VCamEntity
@testable import VCamData

@MainActor
@Suite
struct RecoverablePersistenceTests {
    @Test
    func brokenSceneMetadataIsNotTreatedAsEmpty() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let metadataURL = directory.appending(path: "metadata.json")
        let brokenData = Data("broken json".utf8)
        try brokenData.write(to: metadataURL)

        #expect(throws: (any Error).self) {
            _ = try VCamSceneMetadata.loadOrCreate(from: metadataURL)
        }
        #expect(try Data(contentsOf: metadataURL) == brokenData)
    }

    @Test
    func missingSceneMetadataCreatesEmptyValue() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let metadata = try VCamSceneMetadata.loadOrCreate(from: directory.appending(path: "metadata.json"))
        #expect(metadata.sceneIds.isEmpty)
    }

    @Test
    func sceneMetadataOfANewerVersionIsNeverWritten() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let metadataURL = directory.appending(path: "metadata.json")
        let newer = Data(#"{"version":2,"sceneIds":[1,2]}"#.utf8)
        try newer.write(to: metadataURL)
        let metadata = try VCamSceneMetadata.loadOrCreate(from: metadataURL)
        #expect(metadata.isWrittenByNewerVersion)
        #expect(metadata.sceneIds == [1, 2])

        #expect(throws: SceneFileError.writtenByNewerVersion(2)) {
            try metadata.save(to: metadataURL)
        }
        #expect(try Data(contentsOf: metadataURL) == newer)
    }

    @Test
    func aSceneOfANewerVersionIsNotLoadedAndStaysInTheOrder() throws {
        let store = VCamSceneDataStore(sceneId: .random(in: 1_000_000..<Int32.max))
        defer { try? store.delete() }
        let url = URL.scene(sceneId: store.sceneId)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // An object of a kind this version does not know must not make the scene look broken
        let newer = Data(#"{"id":1,"name":"Talk","version":3,"objects":[{"id":7,"name":"Second","type":{"avatar2":{}}}]}"#.utf8)
        try newer.write(to: url)

        #expect(throws: SceneFileError.writtenByNewerVersion(3)) {
            try store.load()
        }
        let repaired = try VCamSceneDataStore.loadAndRepair(metadata: .init(sceneIds: [store.sceneId]))
        #expect(repaired.scenes.isEmpty)
        #expect(repaired.metadata.sceneIds == [store.sceneId])
        #expect(try Data(contentsOf: url) == newer)
    }

    @Test
    func brokenDisplayParametersBlockWrites() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let fileURL = directory.appending(path: "display-parameters.json")
        let brokenData = Data("broken json".utf8)
        try brokenData.write(to: fileURL)

        let presets = DisplayParameterPresets(fileURL: fileURL)
        #expect(presets.isLoadFailed)
        #expect(presets.addParameter() == nil)

        #expect(presets.isLoadFailed)
        #expect(try Data(contentsOf: fileURL) == brokenData)
    }

    @Test
    func displayParametersRecoverWhenFileBecomesReadable() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let fileURL = directory.appending(path: "display-parameters.json")
        try Data("broken json".utf8).write(to: fileURL)
        let presets = DisplayParameterPresets(fileURL: fileURL)
        #expect(presets.isLoadFailed)

        try FileManager.default.removeItem(at: fileURL)
        #expect(presets.addParameter() != nil)

        #expect(!presets.isLoadFailed)
        #expect(presets.parameters.count == 2)
        #expect(FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)))
    }
}
