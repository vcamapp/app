import FoundationCompat

struct SetupKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(_ key: String) {
        stringValue = key
    }

    init?(stringValue: String) {
        self.init(stringValue)
    }

    init?(intValue: Int) {
        nil
    }
}

/// How one item of a setting is read and written
public struct SetupField<Root> {
    let key: String
    let decode: (KeyedDecodingContainer<SetupKey>, inout Root) throws -> Void
    let encode: (Root, inout KeyedEncodingContainer<SetupKey>) throws -> Void

    /// Keeps the initial value of `Root` when the item is missing
    public init<Value: Codable>(_ key: String, _ keyPath: WritableKeyPath<Root, Value>) {
        self.key = key
        decode = { container, root in
            if let value = try container.decodeIfPresent(Value.self, forKey: SetupKey(key)) {
                root[keyPath: keyPath] = value
            }
        }
        encode = { root, container in
            try container.encode(root[keyPath: keyPath], forKey: SetupKey(key))
        }
    }

    /// Leaves the item out while it has no value
    public init<Value: Codable>(_ key: String, _ keyPath: WritableKeyPath<Root, Value?>) {
        self.key = key
        decode = { container, root in
            root[keyPath: keyPath] = try container.decodeIfPresent(Value.self, forKey: SetupKey(key))
        }
        encode = { root, container in
            try container.encodeIfPresent(root[keyPath: keyPath], forKey: SetupKey(key))
        }
    }

    public init(_ key: String, _ keyPath: WritableKeyPath<Root, Float>) {
        self.key = key
        decode = { container, root in
            if let value = try container.decodeIfPresent(Float.self, forKey: SetupKey(key)) {
                root[keyPath: keyPath] = value
            }
        }
        encode = { root, container in
            try container.encode(root[keyPath: keyPath].finiteSetupValue, forKey: SetupKey(key))
        }
    }

    public init(_ key: String, _ keyPath: WritableKeyPath<Root, Float?>) {
        self.key = key
        decode = { container, root in
            root[keyPath: keyPath] = try container.decodeIfPresent(Float.self, forKey: SetupKey(key))
        }
        encode = { root, container in
            try container.encodeIfPresent(root[keyPath: keyPath]?.finiteSetupValue, forKey: SetupKey(key))
        }
    }
}

private extension Float {
    /// The nearest finite value, as JSON has no infinity and one infinite value would stop the whole file being written
    var finiteSetupValue: Float {
        isNaN ? 0 : min(max(self, -.greatestFiniteMagnitude), .greatestFiniteMagnitude)
    }
}

/// A value of a setting. A missing item reads as its initial value and an unknown item is written back as it was, so
/// an item added later neither breaks an older version nor gets lost when the older version saves the setting again
public protocol SetupObject: Codable {
    init()
    /// `type` is read and written by the side that tells the kinds apart
    static var fields: [SetupField<Self>] { get }
    var extras: [String: SetupJSON] { get set }
}

public extension SetupObject {
    init(from decoder: any Decoder) throws {
        self.init()
        let fields = Self.fields
        let container = try decoder.container(keyedBy: SetupKey.self)
        for field in fields {
            try field.decode(container, &self)
        }
        extras = try SetupExtras.decode(from: decoder, known: fields.map(\.key) + [SetupTyped.key])
    }

    func encode(to encoder: any Encoder) throws {
        try SetupExtras.encode(extras, to: encoder)
        var container = encoder.container(keyedBy: SetupKey.self)
        for field in Self.fields {
            try field.encode(self, &container)
        }
    }
}

/// A value that names in `requires` a feature this version does not know. Skipping the unknown items of such a value
/// would misread it, so it is not used, and the nearest part that can be kept unread (an element of a list, a value
/// told apart by its `type`, or the whole file) is written back as it was
public struct SetupRequirementError: Error, Sendable, Equatable, CustomStringConvertible {
    public let features: [String]

    public var description: String { "SetupRequirementError(\(features))" }
}

/// The items of a value that this version does not read, kept to be written back
public enum SetupExtras {
    /// The names of the features a value needs to be read right. This version knows none, so any name stops the value
    static let requiresKey = "requires"

    static func decode(from decoder: any Decoder, known: some Sequence<String>) throws -> [String: SetupJSON] {
        let container = try decoder.container(keyedBy: SetupKey.self)
        try checkRequirements(in: container)
        let known = Set(known).union([requiresKey])
        var extras: [String: SetupJSON] = [:]
        for key in container.allKeys where !known.contains(key.stringValue) {
            extras[key.stringValue] = try container.decode(SetupJSON.self, forKey: key)
        }
        return extras
    }

    static func encode(_ extras: [String: SetupJSON], to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: SetupKey.self)
        for (key, value) in extras {
            try container.encode(value, forKey: SetupKey(key))
        }
    }

    /// The features named in `requires`, or an empty list when there are none
    public static func requirements(in decoder: any Decoder) throws -> [String] {
        guard let container = try? decoder.container(keyedBy: SetupKey.self) else { return [] }
        return try requirements(in: container)
    }

    private static func checkRequirements(in container: KeyedDecodingContainer<SetupKey>) throws {
        let features = try requirements(in: container)
        guard features.isEmpty else { throw SetupRequirementError(features: features) }
    }

    private static func requirements(in container: KeyedDecodingContainer<SetupKey>) throws -> [String] {
        guard container.contains(SetupKey(requiresKey)) else { return [] }
        return try container.decode([String].self, forKey: SetupKey(requiresKey))
    }
}

/// Reads and writes values told apart by their `type`
public enum SetupTyped {
    static let key = "type"

    public static func type(of decoder: any Decoder) -> String? {
        try? decoder.container(keyedBy: SetupKey.self).decode(String.self, forKey: SetupKey(key))
    }

    public static func encode(_ value: some SetupObject, type: String, to encoder: any Encoder) throws {
        try value.encode(to: encoder)
        var container = encoder.container(keyedBy: SetupKey.self)
        try container.encode(type, forKey: SetupKey(key))
    }
}

/// The elements that could be read, and the ones that could not. One element that cannot be read leaves the others
/// usable, and is written back where it was, as the order can mean something
public struct SetupArray<Element: Codable & Sendable & Identifiable>: Codable, Sendable where Element.ID: Sendable {
    public var elements: [Element] = []
    private var unreadable: [Unreadable] = []

    /// An element this version cannot read, with the IDs of the elements read before it, nearest first, so that it
    /// stays after the nearest of them that is still there however the others are moved or removed
    private struct Unreadable: Sendable {
        let precedingIDs: [Element.ID]
        let json: SetupJSON
    }

    public var unreadableElements: [SetupJSON] { unreadable.map(\.json) }

    public var isEmpty: Bool { elements.isEmpty && unreadable.isEmpty }

    public init(_ elements: [Element] = []) {
        self.elements = elements
    }

    public init(from decoder: any Decoder) throws {
        for item in try [Item](from: decoder) {
            switch item {
            case .element(let element):
                elements.append(element)
            case .unknown(let json):
                unreadable.append(.init(precedingIDs: elements.reversed().map(\.id), json: json))
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        let placements = unreadablePlacements
        var container = encoder.unkeyedContainer()
        for json in placements[nil] ?? [] {
            try container.encode(json)
        }
        for (index, element) in elements.enumerated() {
            try container.encode(element)
            for json in placements[index] ?? [] {
                try container.encode(json)
            }
        }
    }

    /// The unreadable elements by the index of the element they follow, or nil for the ones at the start
    private var unreadablePlacements: [Int?: [SetupJSON]] {
        var indices: [Element.ID: Int] = [:]
        for (index, element) in elements.enumerated() where indices[element.id] == nil {
            indices[element.id] = index
        }
        var placements: [Int?: [SetupJSON]] = [:]
        for item in unreadable {
            placements[item.precedingIDs.lazy.compactMap { indices[$0] }.first, default: []].append(item.json)
        }
        return placements
    }

    private enum Item: Decodable {
        case element(Element)
        case unknown(SetupJSON)

        init(from decoder: any Decoder) throws {
            // A plain `Codable` element skips `requires` like any unknown item, so it is checked here
            if let features = try? SetupExtras.requirements(in: decoder), features.isEmpty,
               let element = try? Element(from: decoder) {
                self = .element(element)
            } else {
                self = .unknown(try SetupJSON(from: decoder))
            }
        }
    }
}

/// A part of a setting kept as it was read
public enum SetupJSON: Codable, Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([SetupJSON])
    case object([String: SetupJSON])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([SetupJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: SetupJSON].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

public extension SetupJSON {
    init(encoding value: some Encodable) throws {
        self = try JSONDecoder().decode(SetupJSON.self, from: JSONEncoder().encode(value))
    }

    func decoded<Value: Decodable>(as type: Value.Type) throws -> Value {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }
}

extension SetupArray: Equatable where Element: Equatable {
    /// Compares where the unreadable elements are written, as the IDs they are kept by may be made anew on each read
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.elements == rhs.elements && lhs.unreadablePlacements == rhs.unreadablePlacements
    }
}

extension SetupArray: Hashable where Element: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(elements)
    }
}
