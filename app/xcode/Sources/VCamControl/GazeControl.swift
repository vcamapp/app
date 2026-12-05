import VCamBridge

@MainActor
public enum GazeControl {
    public static func look(at target: GazeTarget, movesHead: Bool) {
        AvatarBackends.current.setGaze(target, movesHead: movesHead)
    }
}
