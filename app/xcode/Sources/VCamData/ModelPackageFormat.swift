import Foundation

/// A single file holding a model together with the setup that travels with it
public struct ModelPackageFormat: Sendable {
    public struct Contents: Sendable {
        public let modelURL: URL
        public let name: String?
        public let thumbnailURL: URL?
        public let setupURL: URL?
        /// The ID that stays with the avatar across exports, so that a file can be told for a new release of the same avatar.
        /// Anyone can copy it, so it never decides alone that two models are the same
        public let lineageId: UUID?

        public init(modelURL: URL, name: String?, thumbnailURL: URL?, setupURL: URL?, lineageId: UUID?) {
            self.modelURL = modelURL
            self.name = name
            self.thumbnailURL = thumbnailURL
            self.setupURL = setupURL
            self.lineageId = lineageId
        }
    }

    public let fileExtension: String
    let extract: @Sendable (_ package: URL, _ directory: URL) throws -> Contents
    let write: @Sendable (_ contents: Contents, _ package: URL) throws -> Void

    public init(
        fileExtension: String,
        extract: @escaping @Sendable (_ package: URL, _ directory: URL) throws -> Contents,
        write: @escaping @Sendable (_ contents: Contents, _ package: URL) throws -> Void
    ) {
        self.fileExtension = fileExtension
        self.extract = extract
        self.write = write
    }

    /// Reading and writing a model takes long enough to freeze the UI
    @concurrent
    nonisolated func contents(of url: URL, extractedTo directory: URL) async throws -> Contents {
        try NSFileCoordinator.readItem(at: url) { try extract($0, directory) }
    }

    @concurrent
    nonisolated func package(_ contents: Contents, to destination: URL) async throws {
        try write(contents, destination)
    }
}
