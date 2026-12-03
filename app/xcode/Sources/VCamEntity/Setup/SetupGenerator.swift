#if canImport(Darwin)
import Foundation
#elseif canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// The app and version that wrote a file, which every saved file carries and no version reads. A later version can
/// tell a file that an earlier version saved again, dropping what it did not know, and the files of a version with a bug
public enum SetupGenerator {
    public static let key = "generator"

    public static let current: String? = {
#if canImport(Darwin)
        let info = Bundle.main.infoDictionary
        guard let name = info?["CFBundleName"] as? String, let version = info?["CFBundleShortVersionString"] as? String else { return nil }
        // Beta builds share the version
        guard let build = info?["CFBundleVersion"] as? String else { return "\(name) \(version)" }
        return "\(name) \(version) (\(build))"
#else
        return nil
#endif
    }()

    /// A value as its file holds it: its own items, and this version's generator in place of the one read
    public struct Stamped<Value: Encodable>: Encodable {
        private let value: Value

        public init(_ value: Value) {
            self.value = value
        }

        public func encode(to encoder: any Encoder) throws {
            try value.encode(to: encoder)
            guard let current else { return }
            var container = encoder.container(keyedBy: SetupKey.self)
            try container.encode(current, forKey: SetupKey(key))
        }
    }
}
