import Foundation
import Testing
@testable import VCamData

@Suite
final class Live2DModelLocationTests {
    private let root: URL

    init() throws {
        root = try makeTemporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeFile(_ path: String) throws -> URL {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: url)
        return url
    }

    @Test
    func theShallowestSettingIsChosenAndTheFirstByNameAtTheSameDepth() throws {
        try makeFile("model/runtime/deep/a.model3.json")
        try makeFile("model/runtime/b.model3.json")
        let setting = try makeFile("model/runtime/a.model3.json")

        // The temporary directory is under a symlink that listing a folder resolves
        let found = try Live2DModelLocation.settingURL(in: root.appending(path: "model"))
        #expect(found.resolvingSymlinksInPath() == setting.resolvingSymlinksInPath())
    }

    @Test
    func aSettingPickedAsTheFileIsItself() throws {
        let setting = try makeFile("model/a.model3.json")

        #expect(try Live2DModelLocation.settingURL(in: setting) == setting)
    }

    @Test
    func aSettingBelowTheSearchedDepthOrInAPackageIsNotFound() throws {
        try makeFile("1/2/3/4/a.model3.json")
        try makeFile("Library.photoslibrary/a.model3.json")
        try makeFile("other.json")

        #expect(throws: ModelManagerError.invalidModelFile) {
            try Live2DModelLocation.settingURL(in: root)
        }
        #expect(throws: ModelManagerError.invalidModelFile) {
            try Live2DModelLocation.settingURL(in: root.appending(path: "other.json"))
        }
    }
}
