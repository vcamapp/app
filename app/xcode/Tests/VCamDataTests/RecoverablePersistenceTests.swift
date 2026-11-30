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
    func sceneMetadataKeepsWhatANewerVersionAdded() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let metadataURL = directory.appending(path: "metadata.json")
        try Data(#"{"version":1,"sceneIds":[1,2],"folders":[{"name":"Talk"}]}"#.utf8).write(to: metadataURL)
        var metadata = try VCamSceneMetadata.loadOrCreate(from: metadataURL)
        metadata.sceneIds = [2, 1]
        try metadata.save(to: metadataURL)

        let written = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: metadataURL)) as? NSDictionary)
        #expect(written["sceneIds"] as? [Int] == [2, 1])
        #expect(written["folders"] as? [NSDictionary] == [["name": "Talk"]])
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

        #expect(throws: SceneSaveError.self) {
            try metadata.save(to: metadataURL)
        }
        #expect(try Data(contentsOf: metadataURL) == newer)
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
