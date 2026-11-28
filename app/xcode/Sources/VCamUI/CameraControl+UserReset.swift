import AppKit
import VCamControl

extension CameraControl {
    private static let userResetAnimation = ControlAnimation(duration: 0.4, easing: .easeInOut)

    /// A reset the user asks for glides to the initial position, and jumps there under Reduce Motion
    static func resetCameraByUser() async {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            resetCamera()
        } else {
            await resetCamera(animation: userResetAnimation)
        }
    }
}
