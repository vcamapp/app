import Foundation
import VCamEntity

public extension VCamSceneMetadata {
    static func loadOrCreate(from url: URL = .sceneMetadata) throws -> VCamSceneMetadata {
        guard FileManager.default.fileExists(at: url) else {
            return .init()
        }
        return try load(from: url)
    }

    static func load(from url: URL = .sceneMetadata) throws -> VCamSceneMetadata {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(VCamSceneMetadata.self, from: data)
    }

    func save(to url: URL = .sceneMetadata) throws {
        guard !isWrittenByNewerVersion else { throw SceneFileError.writtenByNewerVersion(version) }
        let data = try JSONEncoder().encode(SetupGenerator.Stamped(self))
        try FileManager.default.createDirectoryIfNeeded(at: url.deletingLastPathComponent())
        try data.write(to: url, options: .atomic)
    }
}
