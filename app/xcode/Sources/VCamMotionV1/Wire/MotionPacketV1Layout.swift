// Single source of truth for the V1 packet layout, shared by the encoders
// and the decoders. Any out-of-tree implementation of this protocol must be
// kept synchronized with changes here.
public enum MotionPacketV1Layout {
    public enum Header {
        public static let magic = 0
        public static let version = 4
        public static let packetType = 6
        public static let flags = 7
        public static let packetByteCount = 8
        public static let sessionID = 12
        public static let sequence = 16
        /// Hands packets: the image contact (left joint, right joint, offset x, offset y). Zero in the other packets
        public static let reserved = 20
        public static let timestampNanoseconds = 24
    }

    public enum Face {
        public static let translation = 32
        public static let rotation = 44
        public static let lookAtPoint = 60
        public static let blendShapes = 68
        public static let blendShapeCount = 52
    }

    public enum Hands {
        public static let left = 32
        public static let right = 316

        /// In the header's reserved bytes. Joints are written plus one, so a sender that leaves them zero sends no contact
        public enum Contact {
            public static let leftJoint = 20
            public static let rightJoint = 21
            /// Int8 hundredths of a palm length
            public static let offsetX = 22
            public static let offsetY = 23
        }

        /// In the hands' spare bytes, written like `Contact`
        public enum SecondContact {
            public static let leftJoint = Hands.left + 2
            public static let rightJoint = Hands.right + 2
            public static let offsetX = Hands.left + 3
            public static let offsetY = Hands.right + 3
        }

        public enum Hand {
            public static let state = 0
            /// UInt8 millimeters, 0 when unknown
            public static let palmWidth = 1
            /// Bytes 2 and 3 hold `SecondContact`
            public static let wristPosition = 4
            public static let wristRotation = 16
            public static let normalizedJoints = 32
        }
    }
}
