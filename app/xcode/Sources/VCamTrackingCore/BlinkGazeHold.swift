#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#if canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#endif

/// Keeps the gaze where it was while the eye closes. A gaze read from the eye-look shapes follows the lid as it
/// closes (about half of the downward range at the bottom of a blink), so every blink would roll the eyes down
/// and back up. The hold eases in with the blink, so an eye that stays open passes the gaze through unchanged.
public struct BlinkGazeHold: Sendable {
    /// Blink weights, in the ARKit range, where holding starts and where the gaze stops following
    private static let holdStart: Float = 0.1
    private static let holdEnd: Float = 0.5
    /// The follow rate for a partly closed eye is defined per frame at this interval, and rescaled for other rates
    private static let referenceInterval = 1.0 / 30
    /// After a longer gap the held gaze is out of date
    private static let maximumInterval = 0.5

    private var held: SIMD2<Float>?
    private var previousTime: Double?

    public init() {}

    public mutating func reset() {
        held = nil
        previousTime = nil
    }

    /// - Parameters:
    ///   - lookAtPoint: The gaze of the eye whose blink is `blink`
    ///   - blink: The blink weight of that eye, in the ARKit range
    ///   - time: The time of the observation, in seconds
    public mutating func filter(_ lookAtPoint: SIMD2<Float>, blink: Float, time: Double) -> SIMD2<Float> {
        defer { previousTime = time }
        let closure = Self.smoothStep((blink - Self.holdStart) / (Self.holdEnd - Self.holdStart))
        guard closure > 0, let held, let previousTime, time > previousTime, time - previousTime < Self.maximumInterval else {
            held = lookAtPoint
            return lookAtPoint
        }
        let follow = 1 - pow(closure, Float((time - previousTime) / Self.referenceInterval))
        let gaze = held + (lookAtPoint - held) * follow
        self.held = gaze
        return gaze
    }

    private static func smoothStep(_ x: Float) -> Float {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
}
