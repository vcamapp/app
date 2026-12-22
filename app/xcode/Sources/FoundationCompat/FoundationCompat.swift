// Off Apple platforms the whole of Foundation links in the ICU data, tens of megabytes that nothing here needs

#if canImport(FoundationEssentials)
@_exported import FoundationEssentials
#else
@_exported import Foundation
#endif

public extension [FileAttributeKey: Any] {
    /// The size of the file in bytes. The value is an `NSNumber` on Apple platforms and an unsigned integer elsewhere
    var byteCount: Int? {
        (self[.size] as? Int) ?? (self[.size] as? any BinaryInteger).map { Int(clamping: $0) }
    }
}
