import Foundation
import VCamEntity
import VCamMotionV1
import VCamTrackingCore

/// What one tracking source hands the avatar at a time. Sources run at their own pace, so a frame
/// carries only what its source produced and leaves the rest nil
public struct TrackingFrame: Sendable {
    public var face: Face?
    public var hands: Hands?
    public var facialExpression: FacialExpression?

    public init(face: Face? = nil, hands: Hands? = nil, facialExpression: FacialExpression? = nil) {
        self.face = face
        self.hands = hands
        self.facialExpression = facialExpression
    }

    /// The inputs of the tracking mappings of `mode`, in their order
    public struct Face: Sendable, Equatable {
        public var values: [Float]
        public var mode: TrackingMode

        public init(values: [Float], mode: TrackingMode) {
            self.values = values
            self.mode = mode
        }
    }

    public enum Hands: Sendable {
        /// Wrist and palm points (12 values) or how far each finger is open (10 values), as the camera without
        /// hand tracking 3.0 and VCamMotion version 0 send them. They come from separate resamplers, so one may be nil
        case landmarks(positions: [Float]?, fingers: [Float]?)
        /// A VCamMotion hand packet, version 1, from another app. Its session and order are checked on arrival
        case packet(Data)
        /// Hands made in this process, already in the conventions of the packet
        case pose(HandsPose)
    }
}

/// `HandsPoseV1` held where the OS may not have it, so that `TrackingFrame` exists on every OS the app runs on
public struct HandsPose: Sendable {
    private let storage: any Sendable

    @available(macOS 26.0, iOS 26.0, *)
    public init(_ pose: HandsPoseV1) {
        storage = pose
    }

    @available(macOS 26.0, iOS 26.0, *)
    public var pose: HandsPoseV1 {
        // Only the initializer above stores a value, and it takes nothing else
        storage as! HandsPoseV1
    }
}
