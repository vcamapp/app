import FoundationCompat
import Synchronization

/// The app and version that wrote a file, which every saved file carries and no version reads. A later version can
/// tell a file that an earlier version saved again, dropping what it did not know, and the files of a version with a bug
public enum SetupGenerator {
    public static let key = "generator"

    private static let host = Mutex<String?>(nil)

    public static var current: String? {
        host.withLock { $0 } ?? bundled
    }

    private static let bundled: String? = {
#if canImport(Darwin)
        let info = Bundle.main.infoDictionary
        guard let name = info?["CFBundleName"] as? String, let version = info?["CFBundleShortVersionString"] as? String else { return nil }
        return describe(name: name, version: version, build: info?["CFBundleVersion"] as? String)
#else
        return nil
#endif
    }()

    /// Names the app on platforms where its bundle does not. Call it before anything is saved
    public static func identify(name: String, version: String, build: String) {
        host.withLock { $0 = describe(name: name, version: version, build: build) }
    }

    /// - Parameter build: Beta builds share the version
    private static func describe(name: String, version: String, build: String?) -> String {
        build.map { "\(name) \(version) (\($0))" } ?? "\(name) \(version)"
    }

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
