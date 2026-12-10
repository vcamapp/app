import Testing
@testable import VCamUI

@MainActor
@Suite
struct DeferredSaveTests {
    private static let delay = Duration.milliseconds(500)

    @MainActor
    private final class Saves {
        var count = 0
    }

    private func makeDeferredSave(delay: Duration = delay) -> (DeferredSave, Saves) {
        let saves = Saves()
        return (DeferredSave(delay: delay) { saves.count += 1 }, saves)
    }

    private func waitForSave(_ saves: Saves) async throws {
        for _ in 0..<500 where saves.count == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A drag changes the scene on every frame, and nothing is written until it ends
    @Test
    func changesThatKeepComingAreSavedOnceAfterTheyStop() async throws {
        // Long enough that a sleep stretched by the tests running in parallel never lets the save through
        let delay = Duration.seconds(2)
        let (deferredSave, saves) = makeDeferredSave(delay: delay)

        for _ in 0..<10 {
            deferredSave.schedule(postponing: true)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(saves.count == 0)

        // What ends the drag asks for the save without postponing it again
        deferredSave.schedule()
        try await waitForSave(saves)
        try await Task.sleep(for: delay)
        #expect(saves.count == 1)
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
