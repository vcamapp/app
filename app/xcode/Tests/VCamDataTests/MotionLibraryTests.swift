import Foundation
import Testing
import VCamEntity
@testable import VCamData

@MainActor
@Suite
final class MotionLibraryTests {
    private let directory: URL

    init() throws {
        directory = try makeTemporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeLibrary() -> MotionLibrary {
        MotionLibrary(store: ImportedMotionStore(directory: directory))
    }

    @Test
    func builtInLoopDefaultsDependOnTrigger() throws {
        let library = makeLibrary()
        let motionID = MotionID.builtIn(name: "hi").rawValue

        // Shortcuts act as a start / stop toggle, so they default to loop
        #expect(library.isLoopEnabled(for: motionID, trigger: .toolbar) == false)
        #expect(library.isLoopEnabled(for: motionID, trigger: .shortcut) == true)
    }

    @Test
    func explicitBuiltInLoopSettingIsSharedAcrossTriggers() throws {
        let library = makeLibrary()
        let motionID = MotionID.builtIn(name: "hi").rawValue

        try library.setLoopEnabled(true, for: motionID)
        #expect(library.isLoopEnabled(for: motionID, trigger: .toolbar) == true)

        try library.setLoopEnabled(false, for: motionID)
        #expect(library.isLoopEnabled(for: motionID, trigger: .toolbar) == false)
        #expect(library.isLoopEnabled(for: motionID, trigger: .shortcut) == false)
    }

    @Test
    func importedLoopFollowsRecordRegardlessOfTrigger() throws {
        let library = makeLibrary()
        let record = ImportedMotionRecord(displayName: "Dance")
        try library.store.addRecord(record)

        #expect(library.isLoopEnabled(for: record.motionID, trigger: .shortcut) == false)

        try library.setLoopEnabled(true, for: record.motionID)
        #expect(library.isLoopEnabled(for: record.motionID, trigger: .toolbar) == true)
        #expect(library.isLoopEnabled(for: record.motionID, trigger: .shortcut) == true)
        #expect(library.store.record(id: record.id)?.isLoop == true)
    }
}
