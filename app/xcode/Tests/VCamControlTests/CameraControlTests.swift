import Testing
import VCamBridge
import VCamBridgeTesting
import VCamControl

extension RecordingWhileSuspendedTests {
    @MainActor
    @Suite
    struct CameraControlTests {
        @Test
        func resetCameraResetsTheRenderersCamera() {
            let backend = RecordingAvatarBackend()
            backend.attached {
                CameraControl.resetCamera()
            }
            #expect(backend.calls == [.resetCamera])
        }
    }
}

extension RecordingWhileSuspendedTests {
    @MainActor
    @Suite
    struct CameraControlAdjustTests {
        private struct CameraCall {
            var intent: CameraControlIntent
            var dx: Float
        }

        private func recordedCameraCalls(during body: () async -> Void) async -> [CameraCall] {
            let backend = RecordingAvatarBackend()
            await backend.attached(during: body)
            return backend.calls.compactMap {
                guard case .controlCamera(let intent, let dx, _) = $0 else { return nil }
                return CameraCall(intent: intent, dx: dx)
            }
        }

        private func total(of calls: [CameraCall], _ intent: CameraControlIntent) -> Float {
            calls.filter { $0.intent == intent }.map(\.dx).reduce(0, +)
        }

        private func commitCount(in calls: [CameraCall]) -> Int {
            calls.filter { $0.intent == .commit }.count
        }

        @Test
        func anAdjustmentWithoutAnimationAppliesAtOnce() async {
            let calls = await recordedCameraCalls {
                await CameraControl.adjust(.init(panX: 0.5, zoom: 2))
            }

            #expect(calls.map(\.intent) == [.pan, .magnify, .commit])
            #expect(calls[0].dx == 0.5)
            #expect(calls[1].dx == 2)
        }

        @Test
        func anAnimationSpreadsTheSameTotalOverFrames() async {
            let calls = await recordedCameraCalls {
                await CameraControl.adjust(.init(panX: 0.5, zoom: 4), animation: .init(duration: 0.05, easing: .easeInOut))
            }

            let magnifications = calls.filter { $0.intent == .magnify }.map(\.dx)
            #expect(magnifications.count > 1)
            #expect(abs(magnifications.reduce(1, *) - 4) < 0.001)
            #expect(abs(total(of: calls, .pan) - 0.5) < 0.001)
            #expect(calls.last?.intent == .commit)
            #expect(commitCount(in: calls) == 1)
        }

        @Test
        func anotherAdjustmentTakesOverAndSavesOnce() async {
            let calls = await recordedCameraCalls {
                let first = Task { @MainActor in
                    await CameraControl.adjust(.init(panX: 100), animation: .init(duration: 10, easing: .linear))
                }
                try? await Task.sleep(for: .milliseconds(40))
                await CameraControl.adjust(.init(panX: 1))
                await first.value
            }

            #expect(total(of: calls, .pan) < 10)
            #expect(commitCount(in: calls) == 1)
        }
    }
}

extension RecordingWhileSuspendedTests {
    @MainActor
    @Suite
    struct CameraControlViewTests {
        /// The views sent to the renderer's camera as components, and the camera moves it was asked for
        private func withCamera(
            at view: CameraView, initial: CameraView? = nil, during body: () async -> Void
        ) async -> (sent: [[Float]], current: [Float], intents: [CameraControlIntent]) {
            let backend = RecordingAvatarBackend(cameraView: view)
            if let initial {
                backend.initialCameraView = initial
            }
            await backend.attached(during: body)
            let sent = backend.calls.compactMap { call -> [Float]? in
                guard case .setCameraView(let view) = call else { return nil }
                return Self.components(of: view)
            }
            let intents = backend.calls.compactMap { call -> CameraControlIntent? in
                guard case .controlCamera(let intent, _, _) = call else { return nil }
                return intent
            }
            return (sent, Self.components(of: backend.cameraView), intents)
        }

        private static func components(of view: CameraView) -> [Float] {
            [view.position.x, view.position.y, view.position.z, view.rotation.x, view.rotation.y, view.rotation.z, view.zoom]
        }

        private let initial = CameraView(position: SIMD3(0, 1.4, -1), rotation: .zero, zoom: 1)

        private let start = CameraView(position: SIMD3(0, 1, -3), rotation: SIMD3(10, 350, 0), zoom: 1)
        private let target = CameraView(position: SIMD3(1, 1.5, -2), rotation: SIMD3(0, 20, 0), zoom: 2)

        @Test
        func theViewIsReadFromTheRenderer() async {
            _ = await withCamera(at: start) {
                #expect(CameraControl.view == start)
            }
        }

        @Test
        func aViewWithoutAnimationIsSentOnceAndSaved() async {
            let camera = await withCamera(at: start) {
                await CameraControl.set(target)
            }

            #expect(camera.sent == [[1, 1.5, -2, 0, 20, 0, 2]])
            #expect(camera.intents == [.commit])
        }

        @Test
        func anAnimationEndsAtTheViewAndSavesOnce() async {
            let camera = await withCamera(at: start) {
                await CameraControl.set(target, animation: .init(duration: 0.05, easing: .easeInOut))
            }

            #expect(camera.sent.count > 1)
            #expect(camera.sent.last == [1, 1.5, -2, 0, 380, 0, 2])
            #expect(camera.intents == [.commit])
        }

        @Test
        func turnsTakeTheShortWayRound() {
            let halfway = start.interpolated(to: target, progress: 0.5)

            // From 350 to 20 degrees turns 30 degrees through 0, not 330 degrees back
            #expect(abs(halfway.rotation.y - 365) < 0.001)
            #expect(abs(halfway.rotation.x - 5) < 0.001)
            #expect(halfway.position == SIMD3(0.5, 1.25, -2.5))
        }

        @Test
        func aSwingKeepsLookingAtThePointBothViewsLookAt() {
            // Both look at (0, 1, 0) from 3 away: one from the front, the other from the side
            let front = CameraView(position: SIMD3(0, 1, -3), rotation: SIMD3(0, 0, 0), zoom: 1)
            let side = CameraView(position: SIMD3(-3, 1, 0), rotation: SIMD3(0, 90, 0), zoom: 1)

            let halfway = front.swung(to: side, progress: 0.5)

            let diagonal = 3 * Float(0.5).squareRoot()
            #expect(abs(halfway.rotation.y - 45) < 0.001)
            #expect(abs(halfway.position.x + diagonal) < 0.001)
            #expect(abs(halfway.position.y - 1) < 0.001)
            #expect(abs(halfway.position.z + diagonal) < 0.001)
            #expect(front.swung(to: side, progress: 0).position == front.position)
            #expect(abs(front.swung(to: side, progress: 1).position.x + 3) < 0.001)
        }

        @Test
        func aSwingBetweenViewsLookingTheSameWayMovesStraight() {
            let near = CameraView(position: SIMD3(0, 1, -3), rotation: .zero, zoom: 1)
            let far = CameraView(position: SIMD3(1, 2, -5), rotation: .zero, zoom: 1)

            #expect(near.swung(to: far, progress: 0.5) == near.interpolated(to: far, progress: 0.5))
        }

        @Test
        func anAnimatedResetGlidesFromWhereTheCameraWasAndSavesOnce() async {
            let camera = await withCamera(at: start, initial: initial) {
                await CameraControl.resetCamera(animation: .init(duration: 0.05, easing: .easeInOut))
            }

            #expect(camera.sent.first == [0, 1, -3, 10, 350, 0, 1])
            #expect(camera.sent.count > 2)
            #expect(camera.sent.last.map { zip($0, [0, 1.4, -1, 0, 360, 0, 1]).allSatisfy { abs($0 - $1) < 0.001 } } == true)
            #expect(camera.intents == [.commit])
        }

        @Test
        func aResetWithoutAnimationJumpsAndSaves() async {
            let camera = await withCamera(at: start, initial: initial) {
                await CameraControl.resetCamera(animation: nil)
            }

            #expect(camera.sent.isEmpty)
            #expect(camera.current == [0, 1.4, -1, 0, 0, 0, 1])
            #expect(camera.intents == [.commit])
        }

        @Test
        func loadingASceneStopsAResetOnTheWayWithoutSavingIt() async {
            let saved = CameraView(position: SIMD3(2, 1, -4), rotation: SIMD3(0, 20, 0), zoom: 1)

            let camera = await withCamera(at: start, initial: initial) {
                async let reset: Void = CameraControl.resetCamera(animation: .init(duration: 1, easing: .easeInOut))
                try? await Task.sleep(for: .milliseconds(100))
                CameraControl.load(saved)
                await reset
            }

            #expect(camera.sent.last == [2, 1, -4, 0, 20, 0, 1])
            #expect(camera.intents.isEmpty)
        }

        @Test
        func theZoomChangesByASteadyRatio() {
            let halfway = start.interpolated(to: target, progress: 0.5)

            #expect(abs(halfway.zoom - Float(2).squareRoot()) < 0.001)
        }
    }
}
