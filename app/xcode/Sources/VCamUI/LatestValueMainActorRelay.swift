import Foundation
import Synchronization
import VCamEntity

/// Hands values produced off the main actor over to it. Only the newest value is kept
/// while a hop is pending, which also caps the number of in-flight callbacks at one.
final class LatestValueMainActorRelay<Value: Sendable>: Sendable {
    private let pending = Mutex<Value?>(nil)

    func send(_ value: Value, receive: @escaping @MainActor (Value) -> Void) {
        let isFirstPending = pending.withLock { pending in
            let isFirst = pending == nil
            pending = value
            return isFirst
        }
        // A callback is already scheduled; it will pick up the replaced value
        guard isFirstPending else { return }
        DispatchQueue.runOnMain {
            guard let value = self.pending.withLock({ pending -> Value? in
                defer { pending = nil }
                return pending
            }) else { return }
            receive(value)
        }
    }
}
