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

    /// Where the camera is, in the engine's scene space: the position in meters and Euler angles in
    /// degrees applied in z, x, y order for 3D, and the orthographic zoom for 2D. The scene stores the same values
    public struct View: Sendable, Equatable {
        public var position: SIMD3<Float>
        public var rotation: SIMD3<Float>
        public var zoom: Float

        public init(position: SIMD3<Float>, rotation: SIMD3<Float>, zoom: Float) {
            self.position = position
            self.rotation = rotation
            self.zoom = zoom
        }

        /// Each angle turns the short way round, and the zoom changes by a steady ratio as an adjustment does
        public func interpolated(to target: Self, progress: Float) -> Self {
            let turn = target.rotation - rotation
            return .init(
                position: position + (target.position - position) * progress,
                rotation: rotation + SIMD3(Self.shortTurn(turn.x), Self.shortTurn(turn.y), Self.shortTurn(turn.z)) * progress,
                zoom: zoom * pow(target.zoom / zoom, progress)
            )
        }

        /// Moves as `interpolated(to:progress:)` does, but when both views look at one point, swings around it at a
        /// distance that changes by a steady ratio. A turn then keeps that point in frame instead of cutting through it
        public func swung(to target: Self, progress: Float) -> Self {
            var view = interpolated(to: target, progress: progress)
            guard let distances = distancesToSharedFocus(with: target) else { return view }
            let focus = position + forward * distances.own
            let targetFocus = target.position + target.forward * distances.target
            let distance = distances.own * pow(distances.target / distances.own, progress)
            view.position = focus + (targetFocus - focus) * progress - view.forward * distance
            return view
        }

        /// The engine's camera looks along +z, turned by the pitch around x and then the yaw around y
        private var forward: SIMD3<Float> {
            let pitch = rotation.x * .pi / 180
            let yaw = rotation.y * .pi / 180
            return SIMD3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))
        }

        /// How far along each line of sight the two come closest, or nil when they run side by side or
        /// meet behind either camera
        private func distancesToSharedFocus(with target: Self) -> (own: Float, target: Float)? {
            let alignment = (forward * target.forward).sum()
            let divergence = 1 - alignment * alignment
            guard divergence > 1e-4 else { return nil }
            let offset = position - target.position
            let along = (forward * offset).sum()
            let alongTarget = (target.forward * offset).sum()
            let own = (alignment * alongTarget - along) / divergence
            let other = (alongTarget - alignment * along) / divergence
            return own > 0 && other > 0 ? (own, other) : nil
        }

        private static func shortTurn(_ degrees: Float) -> Float {
            let turn = (degrees + 180).truncatingRemainder(dividingBy: 360)
            return (turn < 0 ? turn + 360 : turn) - 180
        }
    }

    private static let animationSlot = AnimationSlot()

    /// The engine answers with the camera on screen, which a reset or a drag may have moved since the scene was saved
    public static var view: View {
        let values: [Float] = UniBridge.shared.arrayMapper.get(.objectAvatarTransform, size: UniBridge.ArrayType.objectAvatarTransform.elementCount)
        guard values.count == UniBridge.ArrayType.objectAvatarTransform.elementCount else {
            return .init(position: .zero, rotation: .zero, zoom: 1)
        }
        return .init(position: SIMD3(values[0], values[1], values[2]), rotation: SIMD3(values[3], values[4], values[5]), zoom: values[6])
    }

    /// Saves the result in the scene when done. Finishes when the camera is there, or when
    /// another move takes over.
    public static func set(_ view: View, animation: ControlAnimation? = nil) async {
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
            UniBridge.cameraControl(.commit)
            return
        }
        if await animationSlot.run(animation, step: steps()) {
            UniBridge.cameraControl(.commit)
        }
    }

    private static func send(_ view: View) {
        UniBridge.shared.objectAvatarTransform([
            view.position.x, view.position.y, view.position.z,
            view.rotation.x, view.rotation.y, view.rotation.z,
            view.zoom,
        ])
    }

    /// Shows the view a scene was saved with, without saving it again. A move still running would carry on
    /// into the scene and save its own result there
    public static func load(_ view: View) {
        animationSlot.cancel()
        send(view)
    }

    public static func resetCamera() {
        animationSlot.cancel()
        UniBridge.shared.resetCamera()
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
            UniBridge.cameraControl(.pan, dx: adjustment.panX, dy: adjustment.panY)
        }
        if adjustment.orbitX != 0 || adjustment.orbitY != 0 {
            UniBridge.cameraControl(.orbit, dx: adjustment.orbitX, dy: adjustment.orbitY)
        }
        if adjustment.zoom != 1 {
            UniBridge.cameraControl(.magnify, dx: adjustment.zoom)
        }
    }
}
