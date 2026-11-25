import Foundation

/// A single file holding a model together with the setup that travels with it
public struct ModelPackageFormat: Sendable {
    /// What a package was unpacked to. The caller removes `directory` when done
    public struct Contents: Sendable {
        public let directory: URL
        public let modelURL: URL
        public let name: String?
        public let setupURL: URL?

        public init(directory: URL, modelURL: URL, name: String?, setupURL: URL?) {
            self.directory = directory
            self.modelURL = modelURL
            self.name = name
            self.setupURL = setupURL
        }
    }

    public let fileExtension: String
    let extract: @Sendable (URL) throws -> Contents
    let write: @Sendable (_ modelDirectory: URL, _ name: String, _ destination: URL) throws -> Void

    public init(
        fileExtension: String,
        extract: @escaping @Sendable (URL) throws -> Contents,
        write: @escaping @Sendable (_ modelDirectory: URL, _ name: String, _ destination: URL) throws -> Void
    ) {
        self.fileExtension = fileExtension
        self.extract = extract
        self.write = write
    }

    /// Reading and writing a model takes long enough to freeze the UI
    @concurrent
    nonisolated func contents(of url: URL) async throws -> Contents {
        try extract(url)
    }

    @concurrent
    nonisolated func package(modelDirectory: URL, name: String, to destination: URL) async throws {
        try write(modelDirectory, name, destination)
    }
}
