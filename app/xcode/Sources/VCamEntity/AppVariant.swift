/// What differs between the apps built from this package. A value that depends on the variant
/// goes here, so that `#if FEATURE_3` stays out of the code that reads it
public struct AppVariant: Sendable {
    public let modelType: ModelType
    /// The name a model is stored under in its directory of the model library
    public let modelFileName: String
    /// Whether a model is a directory of files rather than a single file
    public let isModelDirectory: Bool
    /// Whether an added model is listed under the name written in it rather than the name of its file
    public let namesModelAfterMetadata: Bool

    public let facialMocapPort: UInt16
    public let motionReceiverPort: UInt16

    /// The GitHub repository whose releases update the app
    public let releaseRepositoryName: String

    /// Whether the avatar has a body for tracking to drive (hands, fingers, full body)
    public let tracksBody: Bool
    public let simulatesWind: Bool
    public let playsImportedMotions: Bool
    public let offersLoopForBuiltInMotions: Bool

#if FEATURE_3
    public static let current = AppVariant(
        modelType: .vrm,
        modelFileName: "model.vrm",
        isModelDirectory: false,
        namesModelAfterMetadata: false,
        facialMocapPort: 49983,
        motionReceiverPort: 34962,
        releaseRepositoryName: "app",
        tracksBody: true,
        simulatesWind: true,
        playsImportedMotions: true,
        offersLoopForBuiltInMotions: false
    )
#else
    public static let current = AppVariant(
        modelType: .live2d,
        modelFileName: "live2d",
        isModelDirectory: true,
        namesModelAfterMetadata: true,
        facialMocapPort: 49984,
        motionReceiverPort: 34963,
        releaseRepositoryName: "app2d",
        tracksBody: false,
        simulatesWind: false,
        playsImportedMotions: false,
        offersLoopForBuiltInMotions: true
    )
#endif
}

public enum ModelType: String, Codable, Hashable, Sendable {
#if FEATURE_3
    case vrm
#else
    case live2d
#endif

    public var displayName: String {
        switch self {
#if FEATURE_3
        case .vrm: return "VRM"
#else
        case .live2d: return "Live2D"
#endif
        }
    }
}
