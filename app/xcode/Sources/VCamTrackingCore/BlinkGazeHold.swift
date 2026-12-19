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

/// Keeps the gaze where it was through a blink. A gaze read from the eye-look shapes follows the lid as it closes
/// (about half of the downward range at the bottom of a blink), and ARKit's eyes dip along with the lid too, so
/// every blink would roll the eyes down and back up.
///
/// The dip is there from the first movement of the lid and stays until the lid has settled, when the lid itself
/// covers little of the eye. So the hold starts from the speed of the lid, goes back to the gaze from before it
/// moved, and lasts until the eye is open again. A lid that stays partly closed (a squint, or the lid following a
/// gaze down) is not a blink, and lets the gaze go after a moment.
public struct BlinkGazeHold: Sendable {
    /// How far the lid closes within `onsetWindow` to be a blink, as a blink weight in the ARKit range
    private static let onset: Float = 0.08
    private static let onsetWindow = 0.11
    /// The blink weight from which the eye counts as closed, however long it stays so
    private static let closed: Float = 0.5
    /// How long a hold lasts with the eye partly closed
    private static let partlyClosedDuration = 0.2
    /// The eye is open again within this share of the way the lid closed, once it has stayed there for `settling`
    private static let openShare: Float = 0.25
    private static let settling = 0.07
    /// The time constant and the length of the return to the gaze after a hold
    private static let easing = 0.05
    private static let easingDuration = 0.25
    /// After a longer gap the held gaze is out of date
    private static let maximumInterval = 0.5

    private struct Sample {
        let time: Double
        let blink: Float
        let gaze: SIMD2<Float>
    }

    private struct Hold {
        let gaze: SIMD2<Float>
        let openBlink: Float
        var peakBlink: Float
        /// When the eye was last closed, or the start of the hold
        var closedAt: Double
        /// Since when the lid has been back where it was
        var openedAt: Double?
    }

    /// The gaze the hold ended on, as the distance from the observed one at that time
    private struct Release {
        let offset: SIMD2<Float>
        let time: Double
    }

    /// The last `onsetWindow`, with the gaze passed on
    private var recent: [Sample] = []
    private var hold: Hold?
    private var release: Release?

    public init() {}

    public mutating func reset() {
        recent.removeAll(keepingCapacity: true)
        hold = nil
        release = nil
    }

    /// - Parameters:
    ///   - lookAtPoint: The gaze of the eye whose blink is `blink`
    ///   - blink: The blink weight of that eye, in the ARKit range
    ///   - time: The time of the observation, in seconds
    public mutating func filter(_ lookAtPoint: SIMD2<Float>, blink: Float, time: Double) -> SIMD2<Float> {
        if let previous = recent.last, time <= previous.time || time - previous.time >= Self.maximumInterval {
            reset()
        }
        recent.removeAll { $0.time < time - Self.onsetWindow }
        if hold == nil, let open = recent.min(by: { $0.blink < $1.blink }), blink - open.blink > Self.onset {
            hold = Hold(gaze: open.gaze, openBlink: open.blink, peakBlink: blink, closedAt: time)
            release = nil
        }
        let gaze = heldGaze(lookAtPoint, blink: blink, time: time) ?? easedGaze(lookAtPoint, time: time)
        recent.append(Sample(time: time, blink: blink, gaze: gaze))
        return gaze
    }

    /// ARKit turns both eyes together, so either one closing moves the gaze. Its lids also follow a gaze down, which
    /// is not the start of a blink
    public mutating func filter(_ face: VCamFaceMotion, time: Double) -> VCamFaceMotion {
        let lids = face.compensatedBlendShape
        return face.looking(at: filter(
            face.blendShape.lookAtPoint, blink: max(lids.eyeBlinkLeft, lids.eyeBlinkRight), time: time))
    }

    /// Nil when there is no hold, or it ends with this observation
    private mutating func heldGaze(_ lookAtPoint: SIMD2<Float>, blink: Float, time: Double) -> SIMD2<Float>? {
        guard var hold else { return nil }
        hold.peakBlink = max(hold.peakBlink, blink)
        if blink >= Self.closed {
            hold.closedAt = time
        }
        let isOpen = blink - hold.openBlink < Self.openShare * (hold.peakBlink - hold.openBlink)
        hold.openedAt = isOpen ? hold.openedAt ?? time : nil
        let hasSettled = hold.openedAt.map { time - $0 >= Self.settling } ?? false
        guard !hasSettled, time - hold.closedAt < Self.partlyClosedDuration else {
            self.hold = nil
            release = Release(offset: hold.gaze - lookAtPoint, time: time)
            return nil
        }
        self.hold = hold
        return hold.gaze
    }

    private mutating func easedGaze(_ lookAtPoint: SIMD2<Float>, time: Double) -> SIMD2<Float> {
        guard let release, time - release.time < Self.easingDuration else {
            release = nil
            return lookAtPoint
        }
        return lookAtPoint + release.offset * Float(exp(-(time - release.time) / Self.easing))
    }
}
