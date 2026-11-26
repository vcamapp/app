#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

@available(iOS 26.0, macOS 26.0, *)
public enum MotionPacketV1Encoder {
    public static func encodeFace(_ motion: VCamMotion, sequence: UInt32, timestampNanoseconds: UInt64, sessionID: UInt32 = 0) -> Data {
        var data = Data(repeating: 0, count: MotionPacketV1Constants.facePacketSize)
        data.withUnsafeMutableBytes { raw in
            let writer = MotionPacketWriter(bytes: raw)
            let face = MotionPacketV1Layout.Face.self
            let blendShape = motion.blendShape
            writer.header(type: .face, size: MotionPacketV1Constants.facePacketSize, sessionID: sessionID, sequence: sequence, timestamp: timestampNanoseconds)
            writer.vector3(motion.head.translation, at: face.translation)
            writer.quaternion(motion.head.rotation, at: face.rotation)
            writer.vector2(blendShape.lookAtPoint, at: face.lookAtPoint)
            for index in 0..<face.blendShapeCount {
                writer.float(blendShape[keyPath: BlendShape.wireOrder[index]], at: face.blendShapes + index * 4)
            }
        }
        return data
    }

    public static func encodeHands(_ hands: HandsPoseV1, sequence: UInt32, timestampNanoseconds: UInt64, sessionID: UInt32 = 0) -> Data {
        var data = Data(repeating: 0, count: MotionPacketV1Constants.handsPacketSize)
        data.withUnsafeMutableBytes { raw in
            let writer = MotionPacketWriter(bytes: raw)
            writer.header(type: .hands, size: MotionPacketV1Constants.handsPacketSize, sessionID: sessionID, sequence: sequence, timestamp: timestampNanoseconds)
            typealias Contact = MotionPacketV1Layout.Hands.Contact
            typealias SecondContact = MotionPacketV1Layout.Hands.SecondContact
            write(hands.contact, writer: writer,
                  at: (Contact.leftJoint, Contact.rightJoint, Contact.offsetX, Contact.offsetY))
            write(hands.secondContact, writer: writer,
                  at: (SecondContact.leftJoint, SecondContact.rightJoint, SecondContact.offsetX, SecondContact.offsetY))
            write(hands.left, at: MotionPacketV1Layout.Hands.left, writer: writer)
            write(hands.right, at: MotionPacketV1Layout.Hands.right, writer: writer)
        }
        return data
    }

    private static func write(_ hand: HandPoseV1, at base: Int, writer: MotionPacketWriter) {
        writer.u8(hand.state.rawValue, at: base + MotionPacketV1Layout.Hands.Hand.state)
        guard hand.state != .missing else {
            writer.float(1, at: base + MotionPacketV1Layout.Hands.Hand.wristRotation + 12)
            return
        }
        writer.u8(palmWidthMillimeters(hand.palmWidth), at: base + MotionPacketV1Layout.Hands.Hand.palmWidth)
        writer.vector3(hand.wristPosition, at: base + MotionPacketV1Layout.Hands.Hand.wristPosition)
        writer.quaternion(hand.wristRotation, at: base + MotionPacketV1Layout.Hands.Hand.wristRotation)
        for index in 0..<MotionPacketV1Constants.normalizedJointCount {
            writer.vector3(hand.normalizedJoints[index], at: base + MotionPacketV1Layout.Hands.Hand.normalizedJoints + index * 12)
        }
    }

    private static func write(
        _ contact: HandContactV1?, writer: MotionPacketWriter,
        at offsets: (leftJoint: Int, rightJoint: Int, offsetX: Int, offsetY: Int)
    ) {
        guard let contact = quantized(contact) else { return }
        writer.u8(UInt8(contact.leftJoint + 1), at: offsets.leftJoint)
        writer.u8(UInt8(contact.rightJoint + 1), at: offsets.rightJoint)
        writer.u8(UInt8(bitPattern: hundredths(contact.offset.x)), at: offsets.offsetX)
        writer.u8(UInt8(bitPattern: hundredths(contact.offset.y)), at: offsets.offsetY)
    }

    /// The contact as written on the wire. Decoders of in-process poses use it to read the same value.
    public static func quantized(_ contact: HandContactV1?) -> HandContactV1? {
        guard let contact, (0..<MotionPacketV1Constants.normalizedJointCount).contains(contact.leftJoint),
              (0..<MotionPacketV1Constants.normalizedJointCount).contains(contact.rightJoint),
              contact.offset.x.isFinite, contact.offset.y.isFinite else { return nil }
        return HandContactV1(
            leftJoint: contact.leftJoint, rightJoint: contact.rightJoint,
            offset: SIMD2(Float(hundredths(contact.offset.x)), Float(hundredths(contact.offset.y))) / 100)
    }

    private static func hundredths(_ value: Float) -> Int8 {
        Int8(clamping: Int((value * 100).rounded()))
    }

    /// The palm width as written on the wire. Decoders of in-process poses use it to read the same value.
    public static func palmWidthMillimeters(_ meters: Float) -> UInt8 {
        guard meters.isFinite, meters > 0 else { return 0 }
        return UInt8(clamping: Int((meters * 1000).rounded()))
    }
}
