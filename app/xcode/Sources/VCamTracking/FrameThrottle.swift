import Foundation
import Synchronization

/// Thins out the camera frames to process while nobody sees the result. The camera itself keeps its frame rate, since
/// changing it would interrupt the capture.
package final class FrameThrottle: Sendable {
    private struct State {
        var minimumInterval: TimeInterval?
        var lastPassedAt: TimeInterval?
    }

    /// Frames arrive with some jitter, and one just short of the interval must not wait for the next
    private static let tolerance: TimeInterval = 0.01

    private let state = Mutex(State())

    package init() {}

    /// nil passes every frame
    package func setMinimumInterval(_ interval: TimeInterval?) {
        state.withLock { $0.minimumInterval = interval }
    }

    package func passes(frameAt time: TimeInterval) -> Bool {
        state.withLock { state in
            // A time going back means that the camera was switched
            if let interval = state.minimumInterval, let last = state.lastPassedAt,
               time >= last, time - last < interval - Self.tolerance {
                return false
            }
            state.lastPassedAt = time
            return true
        }
    }
}
