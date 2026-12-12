import Foundation
import simd
@testable import VCamTrackingCore

/// An argument as the reader read it, copied out of the packet so that tests can keep and compare it
enum OSCArgument: Equatable {
    case int(Int32)
    case float(Float)
    case string(String)
    case bool(Bool)
    case other

    init(_ argument: OSCArgumentView) {
        switch argument {
        case .int(let value): self = .int(value)
        case .float(let value): self = .float(value)
        case .string(let value): self = .string(String(decoding: value, as: UTF8.self))
        case .bool(let value): self = .bool(value)
        case .other: self = .other
        }
    }
}

struct OSCMessage: Equatable {
    var address: String
    var arguments: [OSCArgument]

    func string(at index: Int) -> String? {
        guard arguments.indices.contains(index), case .string(let value) = arguments[index] else { return nil }
        return value
    }
}

extension OSCPacketReader {
    static func messages(in packet: Data) -> [OSCMessage] {
        packet.withUnsafeBytes { bytes in
            var messages: [OSCMessage] = []
            forEachMessage(in: bytes) { message in
                messages.append(OSCMessage(address: String(decoding: message.address, as: UTF8.self),
                                           arguments: message.arguments.map(OSCArgument.init)))
            }
            return messages
        }
    }
}

/// Builds OSC 1.0 packets the way a performer writes them
enum TestOSC {
    static func message(_ address: String, _ arguments: OSCArgument...) -> Data {
        var tags = ","
        var payload = Data()
        for argument in arguments {
            switch argument {
            case .int(let value):
                tags += "i"
                payload += int32(UInt32(bitPattern: value))
            case .float(let value):
                tags += "f"
                payload += int32(value.bitPattern)
            case .string(let value):
                tags += "s"
                payload += string(value)
            case .bool(let value):
                tags += value ? "T" : "F"
            case .other:
                tags += "N"
            }
        }
        return string(address) + string(tags) + payload
    }

    static func bone(_ name: String, position: SIMD3<Float>, rotation: simd_quatf) -> Data {
        let r = rotation.vector
        return message("/VMC/Ext/Bone/Pos", .string(name), .float(position.x), .float(position.y), .float(position.z),
                       .float(r.x), .float(r.y), .float(r.z), .float(r.w))
    }

    static func bundle(_ elements: [Data]) -> Data {
        var data = string("#bundle") + Data(repeating: 0, count: 7) + Data([1])
        for element in elements {
            data += int32(UInt32(element.count)) + element
        }
        return data
    }

    static func string(_ value: String) -> Data {
        var data = Data(value.utf8)
        data.append(contentsOf: [UInt8](repeating: 0, count: 4 - data.count % 4))
        return data
    }

    static func int32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}
