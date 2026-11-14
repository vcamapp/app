import Foundation
import Observation
import VCamControl
import VCamData
import VCamEntity
import VCamTrackingCore

/// Feeds VCam state changes into the EventPublisher while the server runs.
/// Motion, expression and subtitle changes are observed on UniState, and object
/// changes on the scene's objects, which reflect them regardless of the source
/// (the UI, shortcuts, or the API);
/// avatar loads hook into AvatarControl because there is no completion signal.
@MainActor
final class EventBridge {
    private let uniState: UniState
    private let eventPublisher: EventPublisher
    private var observations: [ValueObservation] = []

    init(uniState: UniState = .shared, eventPublisher: EventPublisher = .shared) {
        self.uniState = uniState
        self.eventPublisher = eventPublisher
    }

    func start() {
        guard observations.isEmpty else { return }
        AvatarControl.onLoad = { [weak self] avatarId in
            self?.publish(.avatarLoaded(avatarId: avatarId))
        }
        observations = [
            observeMotionPlaying(),
            observeExpression(),
            observeScene(),
            observeSubtitle(),
            observeTracking(),
            observeObjects(),
            observeShortcuts(),
            observeRunningShortcuts(),
            observeRecording(),
        ]
    }

    func stop() {
        for observation in observations {
            observation.cancel()
        }
        observations.removeAll()
        AvatarControl.onLoad = nil
    }

    private func publish(_ notification: VCamNotification) {
        Task { @MainActor in
            await eventPublisher.publish(notification)
        }
    }

    private func observeMotionPlaying() -> ValueObservation {
        ValueObservation(of: { [uniState] in uniState.isMotionPlaying }) { [weak self] previous, current in
            for (motionId, isPlaying) in current where isPlaying && previous[motionId] != true {
                self?.publish(.motionStarted(motionId: motionId))
            }
            for (motionId, isPlaying) in previous where isPlaying && current[motionId] != true {
                self?.publish(.motionStopped(motionId: motionId))
            }
        }
    }

    private func observeExpression() -> ValueObservation {
        ValueObservation(of: { [uniState] in uniState.currentExpressions }) { [weak self] previous, current in
            if current != previous {
                self?.publish(.expressionChanged(expressions: current.map { ExpressionWeight(name: $0.name, weight: $0.weight) }))
            }
        }
    }

    private func observeSubtitle() -> ValueObservation {
        ValueObservation(of: { [uniState] in uniState.subtitle }) { [weak self] previous, current in
            if current != previous {
                self?.publish(.subtitleChanged(text: current))
            }
        }
    }

    private func observeScene() -> ValueObservation {
        ValueObservation(of: { SceneControl.provider?.activeScene?.id }) { [weak self] previous, current in
            if let current, current != previous {
                self?.publish(.sceneLoaded(sceneId: Int(current)))
            }
        }
    }

    private func observeObjects() -> ValueObservation {
        ValueObservation(of: { SceneObjectControl.provider?.objects ?? [] }) { [weak self] previous, current in
            let previousById = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
            let currentIds = Set(current.map(\.id))
            let added = current.filter { previousById[$0.id] == nil }.map { Int($0.id) }
            let changed = current.filter { object in previousById[object.id].map { $0 != object } ?? false }.map { Int($0.id) }
            let removed = previous.filter { !currentIds.contains($0.id) }.map { Int($0.id) }
            if !added.isEmpty || !changed.isEmpty || !removed.isEmpty {
                self?.publish(.objectsChanged(added: added, changed: changed, removed: removed))
            }
        }
    }

    private func observeTracking() -> ValueObservation {
        ValueObservation(of: {
            Dictionary(uniqueKeysWithValues: TrackingControl.provider?.sources.map { ($0.id, $0.status) } ?? [])
        }) { [weak self] previous, current in
            for (sourceId, status) in current where status == .connected && previous[sourceId] != .connected {
                self?.publish(.trackingConnected(sourceId: sourceId))
            }
            for (sourceId, status) in previous where status == .connected && current[sourceId] != .connected {
                self?.publish(.trackingDisconnected(sourceId: sourceId))
            }
        }
    }

    /// Only what the API shows, so that editing the actions of a shortcut sends nothing
    private func observeShortcuts() -> ValueObservation {
        ValueObservation(of: { ShortcutControl.provider?.shortcuts.map(Shortcut.init) ?? [] }) { [weak self] previous, current in
            if current != previous {
                self?.publish(.shortcutsChanged(shortcuts: current))
            }
        }
    }

    private func observeRunningShortcuts() -> ValueObservation {
        ValueObservation(of: { ShortcutControl.provider?.runningShortcutIDs ?? [] }) { [weak self] previous, current in
            for shortcutId in current.subtracting(previous) {
                self?.publish(.shortcutStarted(shortcutId: shortcutId))
            }
            for shortcutId in previous.subtracting(current) {
                self?.publish(.shortcutFinished(shortcutId: shortcutId))
            }
        }
    }

    private func observeRecording() -> ValueObservation {
        ValueObservation(of: { RecordingControl.provider?.state }) { [weak self] previous, current in
            switch (previous, current) {
            case (.recording?, .recording?):
                break
            case (_, .recording?):
                self?.publish(.recordingStarted)
            case (.recording?, .idle?), (.finishing?, .idle?):
                self?.publish(.recordingStopped)
            default:
                break
            }
        }
    }
}
