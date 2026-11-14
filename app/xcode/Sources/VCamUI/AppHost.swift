/// The kind of process that hosts the UI
public enum AppHost {
    /// The engine's editor. The UI lives in its own floating window beside the editor,
    /// and the editor keeps its application menu and its lifetime
    case engineEditor
    /// An app built around the engine. The UI wraps the engine's drawing view inside the engine's window
    case enginePlayer
    /// An app that draws without an engine. The UI creates the window and handles its close button
    case standalone

    /// Must be set before the first access to `VCamSystem.shared`
    @MainActor public static var current: AppHost = .enginePlayer

    /// False when the host already has a main menu, which the UI then only extends
    var ownsMainMenu: Bool {
        self != .engineEditor
    }
}
