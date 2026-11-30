import Foundation
import VCamEntity

/// What is kept about a model in its own directory rather than in the model list, so that it stays when the list is
/// made again
struct ModelDetails: SetupFile {
    static let fileName = "model.json"
    static let currentVersion = 1
    var version = Self.currentVersion
    /// The same in every export of the model and in what is added from those exports, so that a later version can tell
    /// a new release of the same avatar. Anyone can copy it into a file, so it is a hint and never decides alone that
    /// two models are the same
    var lineageId: UUID?
    var extras: [String: SetupJSON] = [:]

    static var fields: [SetupField<ModelDetails>] {
        [.init("version", \.version), .init("lineageId", \.lineageId)]
    }

    init() {}

    var isEmpty: Bool { lineageId == nil && extras.isEmpty }
}
