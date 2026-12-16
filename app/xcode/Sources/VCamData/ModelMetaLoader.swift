import AppKit
#if FEATURE_3
import VRMKit
#endif

public struct ModelMeta: Hashable, Sendable {
    public var name: String
    public var image: Data?
}

package enum ModelMetaLoader {
#if FEATURE_3
    package static func load(from url: URL) throws -> ModelMeta {
        let vrm = try VRM(withURL: url)
        return ModelMeta(
            name: vrm.name ?? url.deletingPathExtension().lastPathComponent,
            image: (try? vrm.thumbnail).flatMap(pngData(of:))
        )
    }

    private static func pngData(of image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
#else
    package static func load(from url: URL) throws -> ModelMeta {
        let settingURL = try Live2DModelLocation.settingURL(in: url)
        return ModelMeta(name: settingURL.deletingPathExtension().deletingPathExtension().lastPathComponent)
    }
#endif
}
