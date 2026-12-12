import Testing
@testable import VCamUI

@MainActor
@Suite
struct DeferredSaveTests {
    private static let delay = Duration.milliseconds(100)

    @MainActor
    private final class Saves {
        var count = 0
    }

    private func makeDeferredSave(delay: Duration = delay) -> (DeferredSave, Saves) {
        let saves = Saves()
        return (DeferredSave(delay: delay) { saves.count += 1 }, saves)
    }

    private func waitForSave(_ saves: Saves, after count: Int = 0) async throws {
        for _ in 0..<500 where saves.count == count {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A drag changes the scene on every frame, and nothing is written until it ends
    @Test
    func changesThatKeepComingAreSavedOnceAfterTheyStop() async throws {
        let (deferredSave, saves) = makeDeferredSave()
        let start = ContinuousClock.now
        var longestGap = Duration.zero

        while ContinuousClock.now - start < Self.delay * 2 {
            let change = ContinuousClock.now
            deferredSave.schedule(postponing: true)
            try await Task.sleep(for: .milliseconds(20))
            longestGap = max(longestGap, ContinuousClock.now - change)
        }
        // A sleep stretched past the delay by the tests running in parallel is a pause in the changes
        let savedDuringChanges = saves.count
        #expect(savedDuringChanges == 0 || longestGap >= Self.delay)

        // What ends the drag asks for the save without postponing it again
        deferredSave.schedule()
        try await waitForSave(saves, after: savedDuringChanges)
        try await Task.sleep(for: Self.delay)
        #expect(saves.count == savedDuringChanges + 1)
    }

    @Test
    func aChangeIsSavedWithoutWaitingForTheOnesAfterIt() async throws {
        let (deferredSave, saves) = makeDeferredSave()
        let start = ContinuousClock.now

        while saves.count == 0, ContinuousClock.now - start < .seconds(5) {
            deferredSave.schedule()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(saves.count == 1)
    }

    @Test
    func nothingIsSavedAfterACancel() async throws {
        let (deferredSave, saves) = makeDeferredSave()

        deferredSave.schedule()
        deferredSave.cancel()
        try await Task.sleep(for: Self.delay * 2)
        #expect(saves.count == 0)

        deferredSave.schedule()
        try await waitForSave(saves)
        #expect(saves.count == 1)
    }
}
