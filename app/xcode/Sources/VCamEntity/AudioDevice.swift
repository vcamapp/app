#if os(macOS)
import struct AVFAudio.AudioDeviceID
import FoundationCompat

public struct AudioDevice: Hashable, Identifiable, Sendable {
    public init(id: AudioDeviceID, uid: String) {
        self.id = id
        self.uid = uid
    }

    public let id: AudioDeviceID
    public let uid: String
}
#endif
