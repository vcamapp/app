import Foundation

/// How the public API reports a failed begin or cancel, whatever kind of file is uploaded
enum UploadErrorMapping {
    static func begin(_ begin: () throws -> UUID) throws -> UUID {
        do {
            return try begin()
        } catch {
            throw VCamError.importFailed(data: .errorCode("import_failed"))
        }
    }

    static func cancel(_ cancel: () throws -> Void) throws {
        do {
            try cancel()
        } catch {
            throw VCamError.importNotFound(data: .errorCode("import_not_found"))
        }
    }
}
