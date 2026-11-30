#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A value of a type that reads and writes itself with plain `Codable`, such as one whose form was fixed before the
/// rules of ``SetupObject``, kept to the same rules: the items it does not read are written back where they were, at
/// any depth, and a `requires` among them makes the value unreadable (``SetupRequirementError``). The items it reads
/// are found by writing the value again, as the type does not list them. An element of a list is found again by its
/// `id`, or without one by its place while the list keeps its length
public struct SetupPreserved<Value: Codable & Sendable>: Codable, Sendable {
    public var value: Value
    private var unknownItems: [UnknownItem] = []

    private struct UnknownItem: Sendable, Equatable {
        let path: [SetupJSON.PathComponent]
        let json: SetupJSON
    }

    public init(_ value: Value) {
        self.value = value
    }

    public init(from decoder: any Decoder) throws {
        let json = try SetupJSON(from: decoder)
        value = try json.decoded(as: Value.self)
        unknownItems = json.items(missingFrom: try SetupJSON(encoding: value)).map(UnknownItem.init)
        let features = unknownItems.filter { $0.path.last == .key(SetupExtras.requiresKey) }.flatMap { $0.json.featureNames }
        guard features.isEmpty else { throw SetupRequirementError(features: features) }
    }

    public func encode(to encoder: any Encoder) throws {
        var json = try SetupJSON(encoding: value)
        for item in unknownItems {
            json.insert(item.json, at: item.path)
        }
        try json.encode(to: encoder)
    }
}

extension SetupPreserved: Identifiable where Value: Identifiable {
    public var id: Value.ID { value.id }
}

extension SetupPreserved: Equatable where Value: Equatable {}

public extension SetupJSON {
    init(encoding value: some Encodable) throws {
        self = try JSONDecoder().decode(SetupJSON.self, from: JSONEncoder().encode(value))
    }

    func decoded<Value: Decodable>(as type: Value.Type) throws -> Value {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }
}

extension SetupJSON {
    enum PathComponent: Sendable, Equatable {
        case key(String)
        /// An element of a list, found again by its `id` when it has one, or else by its place while the list has
        /// `count` elements
        case element(index: Int, id: SetupJSON?, count: Int)
    }

    /// The items of objects that `known` lacks, by their path
    func items(missingFrom known: SetupJSON, at path: [PathComponent] = []) -> [(path: [PathComponent], json: SetupJSON)] {
        switch (self, known) {
        case (.object(let fields), .object(let knownFields)):
            return fields.sorted { $0.key < $1.key }.flatMap { key, value in
                guard let knownValue = knownFields[key] else { return [(path + [.key(key)], value)] }
                return value.items(missingFrom: knownValue, at: path + [.key(key)])
            }
        case (.array(let elements), .array(let knownElements)) where elements.count == knownElements.count:
            return zip(elements, knownElements).enumerated().flatMap { index, pair in
                let component = PathComponent.element(index: index, id: pair.0.elementID, count: elements.count)
                return pair.0.items(missingFrom: pair.1, at: path + [component])
            }
        default:
            return []
        }
    }

    /// Puts `json` at `path` unless the item is already there or what holds it is gone
    mutating func insert(_ json: SetupJSON, at path: [PathComponent]) {
        guard let component = path.first else { return }
        switch (self, component) {
        case (.object(var fields), .key(let key)):
            if path.count == 1 {
                guard fields[key] == nil else { return }
                fields[key] = json
            } else {
                guard var child = fields[key] else { return }
                child.insert(json, at: Array(path.dropFirst()))
                fields[key] = child
            }
            self = .object(fields)
        case (.array(var elements), .element(let index, let id, let count)) where path.count > 1:
            let found = if let id {
                elements.firstIndex { $0.elementID == id }
            } else {
                elements.count == count ? index : nil
            }
            guard let found else { return }
            elements[found].insert(json, at: Array(path.dropFirst()))
            self = .array(elements)
        default:
            return
        }
    }

    private var elementID: SetupJSON? {
        if case .object(let fields) = self { fields["id"] } else { nil }
    }

    /// The names of `requires`. A value that is not a list of names still asks for something this version cannot tell
    var featureNames: [String] {
        if case .array(let values) = self {
            let names = values.compactMap { if case .string(let name) = $0 { name } else { nil } }
            if names.count == values.count { return names }
        }
        return [String(describing: self)]
    }
}
