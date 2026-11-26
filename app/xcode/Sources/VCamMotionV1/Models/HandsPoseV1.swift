@available(iOS 26.0, macOS 26.0, *)
public struct HandsPoseV1: Sendable {
    public var left: HandPoseV1
    public var right: HandPoseV1
    /// Where the two hands meet in the camera image. Nil when they are apart or the sender does not tell it.
    public var contact: HandContactV1?
    /// Where else the hands meet, on other fingers of both hands, such as the thumbs of a heart whose fingertips meet at the top.
    /// Nil when they meet in one place only.
    public var secondContact: HandContactV1?

    public init(left: HandPoseV1 = .init(), right: HandPoseV1 = .init(), contact: HandContactV1? = nil, secondContact: HandContactV1? = nil) {
        self.left = left
        self.right = right
        self.contact = contact
        self.secondContact = secondContact
    }
}

/// The joints of the left and right hand that are closest to each other in the camera image.
public struct HandContactV1: Sendable, Equatable {
    /// The largest offset the wire holds, in palm lengths
    public static let maximumOffset: Float = 1.27

    /// Joint of the left hand (0-20)
    public var leftJoint: Int
    /// Joint of the right hand (0-20)
    public var rightJoint: Int
    /// From the left joint to the right joint on the image plane, in subject-space axes (x right, y up)
    /// and in palm lengths (joints 0 to 9 averaged over both hands, as they appear in the image).
    /// Sent in hundredths, up to `maximumOffset` per axis.
    public var offset: SIMD2<Float>

    public init(leftJoint: Int, rightJoint: Int, offset: SIMD2<Float>) {
        self.leftJoint = leftJoint
        self.rightJoint = rightJoint
        self.offset = offset
    }
}
