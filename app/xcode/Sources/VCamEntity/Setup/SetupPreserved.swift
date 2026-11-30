#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A value of a type that reads and writes itself with plain `Codable`, such as one whose form was fixed before the
/// rules of ``SetupObject``, kept to the same rules: the items it does not read are written back where they were, at
/// any depth but inside lists, and a `requires` among them makes the value unreadable (``SetupRequirementError``).
/// The items it reads are found by writing the value again, as the type does not list them
public struct SetupPreserved<Value: Codable & Sendable>: Codable, Sendable {
    public var value: Value
    private var unknownItems: [UnknownItem] = []

    private struct UnknownItem: Sendable, Equatable {
        let path: [String]
        let json: SetupJSON
    }

    public init(_ value: Value) {
        self.value = value
    }

    public init(from decoder: any Decoder) throws {
        let json = try SetupJSON(from: decoder)
        value = try json.decoded(as: Value.self)
        unknownItems = json.items(missingFrom: try SetupJSON(encoding: value)).map(UnknownItem.init)
        let features = unknownItems.filter { $0.path.last == SetupExtras.requiresKey }.flatMap { $0.json.featureNames }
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

extension SetupJSON {
    init(encoding value: some Encodable) throws {
        self = try JSONDecoder().decode(SetupJSON.self, from: JSONEncoder().encode(value))
    }

    func decoded<Value: Decodable>(as type: Value.Type) throws -> Value {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }

    /// The items of objects that `known` lacks, by their path of keys. Lists are compared as a whole
    func items(missingFrom known: SetupJSON, at path: [String] = []) -> [(path: [String], json: SetupJSON)] {
        guard case .object(let fields) = self, case .object(let knownFields) = known else { return [] }
        return fields.sorted { $0.key < $1.key }.flatMap { key, value in
            guard let knownValue = knownFields[key] else { return [(path + [key], value)] }
            return value.items(missingFrom: knownValue, at: path + [key])
        }
    }

    /// Puts `json` at `path` unless the item is already there or the object holding it is gone
    mutating func insert(_ json: SetupJSON, at path: [String]) {
        guard case .object(var fields) = self, let key = path.first else { return }
        if path.count == 1 {
            guard fields[key] == nil else { return }
            fields[key] = json
        } else {
            guard var child = fields[key] else { return }
            child.insert(json, at: Array(path.dropFirst()))
            fields[key] = child
        }
        self = .object(fields)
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
