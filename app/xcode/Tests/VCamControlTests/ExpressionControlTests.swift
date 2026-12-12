import Testing
import VCamBridge
import VCamBridgeTesting
import VCamControl
import VCamData

extension RecordingWhileSuspendedTests {
    @MainActor
    @Suite
    struct ExpressionControlTests {
        private func appliedNames(during body: () -> Void) -> [String] {
            let backend = RecordingAvatarBackend()
            backend.attached(during: body)
            return backend.calls.compactMap {
                guard case .applyExpression(let name) = $0 else { return nil }
                return name
            }
        }

        private struct ExpressionChange: Sendable, CustomTestStringConvertible {
            enum Action {
                case apply(String)
                case toggle(String)
                case clear
            }

            var testDescription: String
            var current: String?
            var action: Action
            var applied: String
            var result: String?
        }

        @Test(arguments: [
            ExpressionChange(testDescription: "apply sends the expression name",
                             action: .apply("Joy"), applied: "Joy", result: "Joy"),
            ExpressionChange(testDescription: "applying the current expression keeps it",
                             current: "Joy", action: .apply("Joy"), applied: "Joy", result: "Joy"),
            ExpressionChange(testDescription: "applying another expression replaces it",
                             current: "Joy", action: .apply("Angry"), applied: "Angry", result: "Angry"),
            ExpressionChange(testDescription: "clear takes the expression off",
                             current: "Joy", action: .clear, applied: "", result: nil),
            ExpressionChange(testDescription: "toggling the current expression clears it",
                             current: "Joy", action: .toggle("Joy"), applied: "", result: nil),
            ExpressionChange(testDescription: "toggling another expression replaces it",
                             current: "Joy", action: .toggle("Angry"), applied: "Angry", result: "Angry"),
        ])
        private func anExpressionChangeReachesTheRendererAndTheState(change: ExpressionChange) {
            let state = UniState()
            state.currentExpressionName = change.current

            let applied = appliedNames {
                switch change.action {
                case .apply(let name):
                    ExpressionControl.apply(name: name, state: state)
                case .toggle(let name):
                    ExpressionControl.toggle(name: name, state: state)
                case .clear:
                    ExpressionControl.clear(state: state)
                }
            }

            #expect(applied == [change.applied])
            #expect(state.currentExpressionName == change.result)
        }

        @Test
        func gazeSendsItsTarget() {
            let backend = RecordingAvatarBackend()
            backend.attached {
                GazeControl.look(at: .direction(yaw: 30, pitch: -5), movesHead: false)
                GazeControl.look(at: .camera, movesHead: true)
                GazeControl.look(at: .auto, movesHead: true)
            }

            #expect(backend.calls == [
                .setGaze(.direction(yaw: 30, pitch: -5), movesHead: false),
                .setGaze(.camera, movesHead: true),
                .setGaze(.auto, movesHead: true),
            ])
        }
    }
}

extension RecordingWhileSuspendedTests {
    @MainActor
    @Suite
    struct ExpressionControlFadeTests {
        private func recordedTransitions(during body: () async -> Void) async -> [(expressions: [String: Float], duration: Float, easing: TransitionEasing)] {
            let backend = RecordingAvatarBackend()
            await backend.attached(during: body)
            return backend.calls.compactMap {
                guard case .applyExpressions(let names, let weights, let duration, let easing) = $0 else { return nil }
                return (Dictionary(uniqueKeysWithValues: zip(names, weights)), duration, easing)
            }
        }

        @Test
        func aWeightGoesToTheRendererWithoutAFade() async {
            let state = UniState()

            let transitions = await recordedTransitions {
                await ExpressionControl.apply([.init(name: "Joy", weight: 0.5)], animation: nil, state: state)
            }

            #expect(transitions.count == 1)
            #expect(transitions.first?.expressions == ["Joy": 0.5])
            #expect(transitions.first?.duration == 0)
            #expect(state.currentExpressionName == "Joy")
        }

        @Test
        func aFadeGoesToTheRendererAndWaitsForItsEnd() async {
            let state = UniState()
            let start = ContinuousClock.now

            let transitions = await recordedTransitions {
                await ExpressionControl.apply([.init(name: "Joy", weight: 1)], animation: .init(duration: 0.05, easing: .easeOut), state: state)
            }

            #expect(ContinuousClock.now - start >= .milliseconds(50))
            #expect(transitions.first?.duration == 0.05)
            #expect(transitions.first?.easing == .easeOut)
        }

        @Test
        func aFullWeightWithoutAFadeUsesThePlainPath() async {
            let state = UniState()

            let transitions = await recordedTransitions {
                await ExpressionControl.apply([.init(name: "Joy", weight: 1)], animation: nil, state: state)
            }

            #expect(transitions.isEmpty)
            #expect(state.currentExpressionName == "Joy")
        }

        @Test
        func everyExpressionOfAMixReachesTheRenderer() async {
            let state = UniState()
            let mix = [AppliedExpression(name: "笑顔", weight: 0.7), AppliedExpression(name: "a=b,c", weight: 0.3)]

            let transitions = await recordedTransitions {
                await ExpressionControl.apply(mix, animation: nil, state: state)
            }

            #expect(transitions.first?.expressions == ["笑顔": 0.7, "a=b,c": 0.3])
            #expect(state.currentExpressions == mix)
            #expect(state.currentExpressionName == "笑顔")
        }

        @Test
        func aWeightOfZeroIsNotApplied() async {
            let state = UniState()

            let transitions = await recordedTransitions {
                await ExpressionControl.apply([.init(name: "Joy", weight: 0.5), .init(name: "Angry", weight: 0)], animation: nil, state: state)
            }

            #expect(transitions.first?.expressions == ["Joy": 0.5])
            #expect(state.currentExpressions == [.init(name: "Joy", weight: 0.5)])
        }

        @Test
        func clearingWithAFadeReportsNoExpressionFromTheStart() async {
            let state = UniState()
            state.currentExpressionName = "Joy"

            let transitions = await recordedTransitions {
                await ExpressionControl.apply([], animation: .init(duration: 0.03, easing: .linear), state: state)
            }

            #expect(transitions.first?.expressions == [:])
            #expect(transitions.first?.duration == 0.03)
            #expect(state.currentExpressionName == nil)
        }
    }
}
