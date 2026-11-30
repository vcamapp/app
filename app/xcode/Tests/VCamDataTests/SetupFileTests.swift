import Foundation
import Testing
import VCamEntity

/// The rules every setting file follows
@Suite
struct SetupFileTests {
    private struct Details: SetupFile {
        static let fileName = "details.json"
        static let currentVersion = 1
        var version = Self.currentVersion
        var name: String?
        var extras: [String: SetupJSON] = [:]

        static var fields: [SetupField<Details>] {
            [.init("version", \.version), .init("name", \.name)]
        }

        var isEmpty: Bool { name == nil && extras.isEmpty }
    }

    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func write(_ text: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: directory.appending(path: Details.fileName))
    }

    private func written() throws -> NSDictionary {
        let data = try Data(contentsOf: directory.appending(path: Details.fileName))
        return try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    @Test
    func theWriterIsWrittenInPlaceOfTheOneRead() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try write(#"{"version":1,"generator":"VCamNova 9.0.0 (1)","theme":"dark"}"#)
        let details = try #require(try Details.read(in: directory))
        #expect(details.extras.keys.sorted() == ["theme"])

        try details.write(to: directory)
        let written = try written()
        #expect(written["generator"] as? String == SetupGenerator.current)
        #expect(written["theme"] as? String == "dark")
    }

    @Test
    func aFileLargerThanAnySettingIsNotRead() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try write(#"{"version":1,"padding":""# + String(repeating: " ", count: SetupFileLimit.maximumSize) + #""}"#)
        #expect {
            try Details.read(in: directory)
        } throws: { error in
            if case .invalidFile = error as? SetupFileError { true } else { false }
        }
    }
}
