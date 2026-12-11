import Foundation
import Testing
import VCamLibrary

@Suite
struct LibraryStoreTests {
    private struct Settings: LibrarySettings, Equatable {
        static let currentVersion = 1

        var version = Self.currentVersion
        var displayName: String
        var isLoop = false
    }

    private let root: URL
    private let store: LibraryStore<Settings>

    init() {
        root = URL.temporaryDirectory.appending(path: "library-tests-\(LibraryID.make())")
        store = LibraryStore(
            root: root,
            directoryName: "motions",
            modelFileName: .fixed("model.vrma"),
            temporaryDirectory: root.appending(path: "tmp")
        )
    }

    @Test
    func storedItemsAreListedByNameAndRemovedAsAWhole() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let wave = try store.store(settings: Settings(displayName: "wave")) { try Data("wave".utf8).write(to: $0) }
        let bow = try store.store(settings: Settings(displayName: "Bow")) { try Data("bow".utf8).write(to: $0) }
        let names = store.stored { $0.lowercased() < $1.lowercased() }.map(\.settings.displayName)
        #expect(names == ["Bow", "wave"])
        #expect(try Data(contentsOf: try #require(store.url(of: wave))) == Data("wave".utf8))
        store.remove(id: bow)
        #expect(!FileManager.default.fileExists(atPath: store.directory(of: bow).path))
        #expect(store.stored { $0 < $1 }.map(\.id) == [wave])
    }

    @Test
    func anItemIsStoredUnderTheIdentifierItAlreadyHas() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let id = LibraryID.make()
        #expect(try store.store(settings: Settings(displayName: "a"), as: id) == id)
        #expect(store.isStored(id: id))
    }

    @Test
    func aFailedWriteLeavesNothingBehind() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: CocoaError.self) {
            try store.store(settings: Settings(displayName: "a")) { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #expect(store.stored { $0 < $1 }.isEmpty)
        let staged = (try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "tmp").path)) ?? []
        #expect(staged.isEmpty)
    }

    @Test
    func aDirectoryWithoutSettingsIsRemovedWhenListing() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let leftover = store.directory(of: LibraryID.make())
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        #expect(store.stored { $0 < $1 }.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
    }

    @Test
    func settingsFromANewerAppAreNeitherListedNorOverwritten() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try store.store(settings: Settings(displayName: "a"))
        var newer = Settings(displayName: "a")
        newer.version = Settings.currentVersion + 1
        try LibraryJSON.write(newer, to: store.settingsURL(of: id))
        let written = try Data(contentsOf: store.settingsURL(of: id))
        #expect(store.settings(of: id) == nil)
        #expect(store.stored { $0 < $1 }.isEmpty)
        #expect(try !store.rename(id: id, to: "b"))
        #expect(try Data(contentsOf: store.settingsURL(of: id)) == written)
    }

    @Test
    func renamingKeepsTheOtherSettings() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let id = try store.store(settings: Settings(displayName: "a", isLoop: true))
        #expect(try store.rename(id: id, to: "b"))
        #expect(store.settings(of: id) == Settings(displayName: "b", isLoop: true))
    }

    @Test
    func theArrangedOrderIsKeptInTheMeta() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(store.order.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.metaURL.path))
        store.setOrder(["c", "a"])
        #expect(store.order == ["c", "a"])
        store.removeFromOrder("c")
        #expect(store.order == ["a"])
        #expect(store.stored { $0 < $1 }.isEmpty)
        #expect(FileManager.default.fileExists(atPath: store.metaURL.path))
    }

    @Test
    func aMetaFromANewerAppIsNeitherReadNorOverwritten() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let newer = Data(#"{"version":99,"order":["a"]}"#.utf8)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try newer.write(to: store.metaURL)
        #expect(store.meta() == nil)
        #expect(store.order.isEmpty)
        store.setOrder(["b"])
        #expect(try Data(contentsOf: store.metaURL) == newer)
    }

    @Test
    func unlistedElementsGoAfterTheArrangedOnes() {
        let sorted = ["b", "a", "z"].sorted(byStoredOrder: ["z"], id: { $0 }, unlistedFirst: false, then: <)
        #expect(sorted == ["z", "a", "b"])
        let unlistedFirst = ["b", "a", "z"].sorted(byStoredOrder: ["z"], id: { $0 }, unlistedFirst: true, then: <)
        #expect(unlistedFirst == ["a", "b", "z"])
    }
}
