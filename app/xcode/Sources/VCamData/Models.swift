import Foundation
import VCamEntity

public struct Models: Codable, Sendable {
    var models: [Model]
    var lastModelId: UUID?

    public static var modelsDirectory: URL {
        .applicationSupportDirectoryWithBundleID.appending(path: "models")
    }

    public static let metaFileName = "meta.json"

    public static var metaURL: URL {
        modelsDirectory.appending(path: metaFileName)
    }

    public static func modelDirectory(ofName name: String) -> URL {
        modelsDirectory.appending(path: name)
    }

    /// Where what is set up for the model is kept, or nil for a file outside the library,
    /// as the folder next to it can be anything
    public static func setupDirectory(forModelAt url: URL) -> URL? {
        let directory = url.deletingLastPathComponent()
        guard directory.deletingLastPathComponent().standardizedFileURL.pathComponents
                == modelsDirectory.standardizedFileURL.pathComponents else { return nil }
        return setupDirectory(ofName: directory.lastPathComponent)
    }

    fileprivate static func setupDirectory(ofName name: String) -> URL {
        modelDirectory(ofName: name).appending(path: "setup")
    }

    public struct Model: Identifiable, Codable, Equatable, Hashable, Sendable {
        public let id: UUID
        public var name: String
        public var displayName: String?
        public let type: ModelType
        public let createdAt: Date

        public init(
            id: UUID = UUID(),
            name: String,
            displayName: String? = nil,
            type: ModelType,
            createdAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.displayName = displayName
            self.type = type
            self.createdAt = createdAt
        }

        public var localizedName: String {
            displayName ?? name
        }
    }
}

public struct ModelItem: Identifiable, Hashable, Sendable {
    public let model: Models.Model
    public var status: ModelStatus
    public var thumbnail: Data?

    public var id: UUID { model.id }

    public enum ModelStatus: String, Hashable, Sendable {
        case valid
        case missing
    }
}

extension Models.Model {
    static var thumbnailFileName: String { "thumbnail.png" }

    public var rootURL: URL {
        Models.modelDirectory(ofName: name)
    }

    public var modelURL: URL {
        rootURL.appending(path: AppVariant.current.modelFileName)
    }

    /// What was set up for this model and travels with it
    var setupURL: URL {
        Models.setupDirectory(ofName: name)
    }

    public var thumbnailURL: URL {
        rootURL.appending(path: Self.thumbnailFileName)
    }

    public func loadThumbnailData() -> Data? {
        try? Data(contentsOf: thumbnailURL)
    }
}
