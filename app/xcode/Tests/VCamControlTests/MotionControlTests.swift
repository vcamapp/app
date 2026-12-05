import Foundation
import Testing
import VCamEntity
import VCamData
import VCamBridgeTesting
import VCamControl

@MainActor
@Suite
struct MotionControlTests {
    private static let builtInMotionID = MotionID.builtIn(name: "hi").rawValue

    private static let library: MotionLibrary = {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "MotionControlTests")
            .appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return MotionLibrary(store: ImportedMotionStore(
            manifestURL: directory.appending(path: "manifest.json"),
            filesDirectory: directory.appending(path: "files")
        ))
    }()

    private func recordedCalls(during body: () -> Void) -> [RecordingAvatarBackend.Call] {
        let backend = RecordingAvatarBackend()
        backend.attached(during: body)
        return backend.calls
    }

    @Test
    func togglePlaysStoppedMotionWithShortcutLoopDefault() {
        let calls = recordedCalls {
            MotionControl.toggle(id: Self.builtInMotionID, trigger: .shortcut, library: Self.library, state: UniState())
        }
        #expect(calls == [.playMotion(id: Self.builtInMotionID, isLoop: true)])
    }

    @Test
    func togglePlaysStoppedMotionWithoutLoopFromToolbar() {
        let calls = recordedCalls {
            MotionControl.toggle(id: Self.builtInMotionID, trigger: .toolbar, library: Self.library, state: UniState())
        }
        #expect(calls == [.playMotion(id: Self.builtInMotionID, isLoop: false)])
    }

    @Test
    func toggleStopsPlayingMotion() {
        let state = UniState()
        state.isMotionPlaying[Self.builtInMotionID] = true
        let calls = recordedCalls {
            MotionControl.toggle(id: Self.builtInMotionID, trigger: .shortcut, library: Self.library, state: state)
        }
        #expect(calls == [.stopMotion(id: Self.builtInMotionID)])
    }

    @Test
    func stopAllStopsOnlyPlayingMotions() {
        let state = UniState()
        state.isMotionPlaying = ["b": true, "a": true, "c": false]
        let calls = recordedCalls {
            MotionControl.stopAll(state: state)
        }
        #expect(calls == [.stopMotion(id: "a"), .stopMotion(id: "b")])
    }

    @Test
    func toggleIgnoresUnknownMotions() {
        let calls = recordedCalls {
            MotionControl.toggle(id: MotionID.imported(id: UUID()).rawValue, trigger: .shortcut, library: Self.library, state: UniState())
            MotionControl.toggle(id: "invalid", trigger: .shortcut, library: Self.library, state: UniState())
        }
        #expect(calls.isEmpty)
    }
}

@MainActor
@Suite
struct MotionControlWaitTests {
    @Test
    func waitingLastsUntilTheMotionHasPlayedAndStopped() async {
        let state = UniState()
        let waiting = Task { @MainActor in
            await MotionControl.waitUntilStopped(id: "m", state: state)
            return true
        }
        try? await Task.sleep(for: .milliseconds(60))
        state.isMotionPlaying = ["m": true]
        try? await Task.sleep(for: .milliseconds(60))
        state.isMotionPlaying = ["m": false]

        #expect(await waiting.value)
    }

    @Test
    func waitingEndsWhenCancelled() async {
        let state = UniState()
        state.isMotionPlaying = ["m": true]
        let waiting = Task { @MainActor in
            await MotionControl.waitUntilStopped(id: "m", state: state)
        }
        try? await Task.sleep(for: .milliseconds(40))

        waiting.cancel()
        await waiting.value
    }
}
