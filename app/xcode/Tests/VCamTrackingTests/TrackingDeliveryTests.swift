import Foundation
import Testing
import VCamBridgeTesting
import VCamMotionV1
import VCamTrackingCore
@testable import VCamTracking

/// What reaches the avatar from each tracking source, value for value
@MainActor
@Suite(.serialized)
struct TrackingDeliveryTests {
    private static func settings(handTracking: Bool) -> VCamMotionTrackingSettings {
        .init(
            isFaceTrackingEnabled: false, isHandTrackingEnabled: handTracking, useEyeTracking: false,
            useVowelEstimation: false, mirrorsTracking: false, handConfiguration: (open: 0.1, close: 0.9, isFingerEnabled: true)
        )
    }

    private static func motion() -> VCamMotion {
        VCamMotion(rawData: Data(count: MemoryLayout<VCamMotion>.size))
    }

    @Test(arguments: [TrackingMode.blendShape, .perfectSync])
    func faceValuesArriveWithTheBlinkSettingApplied(_ mode: TrackingMode) {
        let count = mode == .blendShape ? 12 : 60
        let values = (0..<count).map { Float($0) / Float(count) }
        let backend = RecordingAvatarBackend()
        backend.attached {
            Tracking.shared.sendFaceValues(values, mode: mode)
        }

        let expected = BlinkSourceValues.applying(
            Tracking.shared.blinkSource, to: values, mode: mode, mirrored: Tracking.shared.mirrorsTracking)
        #expect(backend.deliveries == [.face(expected, mode: mode)])
    }

    @Test
    func aHandPacketFromAnotherAppArrivesAsItCame() {
        let packet = Data((0..<600).map { UInt8(truncatingIfNeeded: $0) })
        let tracking = VCamMotionTracking(smoothing: .init(value: 0))
        let backend = RecordingAvatarBackend()
        backend.attached {
            tracking.applyHandsV1(packet, settings: Self.settings(handTracking: true))
            tracking.applyHandsV1(packet, settings: Self.settings(handTracking: false))
        }

        #expect(backend.deliveries == [.handPacket(packet)])
    }

    @Test
    func legacyHandsArriveAsPositionsAndFingers() throws {
        let tracking = VCamMotionTracking(smoothing: .init(value: 0))
        let backend = RecordingAvatarBackend()
        backend.attached {
            tracking.applyLegacyHands(Self.motion(), settings: Self.settings(handTracking: true), receivedAt: 1)
        }

        #expect(backend.deliveries.count == 2)
        guard case .handPositions(let positions) = try #require(backend.deliveries.first),
              case .fingers(let fingers) = try #require(backend.deliveries.last) else {
            Issue.record("Got \(backend.deliveries)")
            return
        }
        #expect(positions.count == 12)
        #expect(fingers.count == 10)
        // A hand that is not tracked parks its wrist off the image, so the avatar drops it at once
        #expect(positions[0] == VCamHands.Hand.missing.wrist.x)
        #expect(positions[2] == VCamHands.Hand.missing.wrist.x)
    }
}
