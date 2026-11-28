import Foundation

extension FileManager {
    public func fileExists(at url: URL) -> Bool {
        fileExists(atPath: url.path(percentEncoded: false))
    }

    public func createDirectoryIfNeeded(at url: URL) throws {
        if !fileExists(at: url) {
            try createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}
