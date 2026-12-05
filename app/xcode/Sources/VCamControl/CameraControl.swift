import Foundation
import VCamBridge

@MainActor
public enum CameraControl {
    /// Amounts are relative to where the camera is. Pan and orbit are fractions of the output
    /// height, and zoom is a magnification: 2 shows the avatar twice as large
    public struct Adjustment: Sendable {
        public var panX: Float
        public var panY: Float
        public var orbitX: Float
        public var orbitY: Float
        public var zoom: Float

        public init(panX: Float = 0, panY: Float = 0, orbitX: Float = 0, orbitY: Float = 0, zoom: Float = 1) {
            self.panX = panX
            self.panY = panY
            self.orbitX = orbitX
            self.orbitY = orbitY
            self.zoom = zoom
        }

        fileprivate func scaled(by scale: Float) -> Self {
            // Equal steps of a magnification are ratios, so it looks steady on the way
            .init(panX: panX * scale, panY: panY * scale, orbitX: orbitX * scale, orbitY: orbitY * scale, zoom: pow(zoom, scale))
        }
    }

    private static let animationSlot = AnimationSlot()

    public static var view: CameraView {
        AvatarBackends.current.cameraView
    }

    /// Saves the result in the scene when done. Finishes when the camera is there, or when
    /// another move takes over.
    public static func set(_ view: CameraView, animation: ControlAnimation? = nil) async {
        await move(animation) {
            send(view)
        } steps: {
            let start = Self.view
            return { progress in
                send(start.interpolated(to: view, progress: Float(progress)))
            }
        }
    }

    /// Moves at once, or by the steps that `steps` prepares before the move still running is cancelled, and saves
    /// the result in the scene unless another move took over
    private static func move(
        _ animation: ControlAnimation?, immediately: () -> Void, steps: () -> @MainActor (Double) -> Void
    ) async {
        guard let animation else {
            animationSlot.cancel()
            immediately()
            AvatarBackends.current.controlCamera(.commit, dx: 0, dy: 0)
            return
        }
        if await animationSlot.run(animation, step: steps()) {
            AvatarBackends.current.controlCamera(.commit, dx: 0, dy: 0)
        }
    }

    private static func send(_ view: CameraView) {
        AvatarBackends.current.setCameraView(view)
    }

    /// Shows the view a scene was saved with, without saving it again. A move still running would carry on
    /// into the scene and save its own result there
    public static func load(_ view: CameraView) {
        animationSlot.cancel()
        send(view)
    }

    public static func resetCamera() {
        animationSlot.cancel()
        AvatarBackends.current.resetCamera()
    }

    /// Goes to the initial position and saves the result in the scene. Finishes when the camera is
    /// there, or when another move takes over.
    public static func resetCamera(animation: ControlAnimation?) async {
        await move(animation) {
            resetCamera()
        } steps: {
            // Only the engine knows the initial position, so it resets first and the camera goes back
            // to glide there. Both happen before the next frame is drawn
            let start = view
            resetCamera()
            let target = view
            send(start)
            return { progress in
                send(start.swung(to: target, progress: Float(progress)))
            }
        }
    }

    /// Saves the result in the scene when done. Finishes when the camera has moved, or when
    /// another adjustment takes over.
    public static func adjust(_ adjustment: Adjustment, animation: ControlAnimation? = nil) async {
        await move(animation) {
            apply(adjustment)
        } steps: {
            // The engine takes amounts relative to where the camera is, so each frame sends what it adds
            var applied: Float = 0
            return { progress in
                let target = Float(progress)
                apply(adjustment.scaled(by: target - applied))
                applied = target
            }
        }
    }

    private static func apply(_ adjustment: Adjustment) {
        if adjustment.panX != 0 || adjustment.panY != 0 {
            AvatarBackends.current.controlCamera(.pan, dx: adjustment.panX, dy: adjustment.panY)
        }
        if adjustment.orbitX != 0 || adjustment.orbitY != 0 {
            AvatarBackends.current.controlCamera(.orbit, dx: adjustment.orbitX, dy: adjustment.orbitY)
        }
        if adjustment.zoom != 1 {
            AvatarBackends.current.controlCamera(.magnify, dx: adjustment.zoom, dy: 0)
        }
    }
}
