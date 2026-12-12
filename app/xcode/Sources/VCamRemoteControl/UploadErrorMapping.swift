import Foundation

/// How the public API reports a failed begin, commit or cancel, whatever kind of file is uploaded
enum UploadErrorMapping {
    static func begin(_ begin: () throws -> UUID) throws -> UUID {
        do {
            return try begin()
        } catch {
            throw VCamError.importFailed(data: .errorCode("import_failed"))
        }
    }

    /// - Parameter invalidContent: What a file that can't be read is reported as, with every other failure as a failed import.
    ///   Without it, only the failures of the upload itself are mapped
    @MainActor
    static func commit<Result>(invalidContent: VCamError? = nil, _ commit: () async throws -> Result) async throws -> Result {
        do {
            return try await commit()
        } catch UploadError.importNotFound {
            throw VCamError.importNotFound(data: .errorCode("import_not_found"))
        } catch UploadError.invalidUpload {
            throw VCamError.importFailed(data: .errorCode("import_failed"))
        } catch {
            guard let invalidContent else { throw error }
            throw error as? UploadError == .invalidContent ? invalidContent : VCamError.importFailed(data: .errorCode("import_failed"))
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
