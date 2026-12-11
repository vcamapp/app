import Foundation
import CoreGraphics
import VCamEntity
import VCamData
import VCamDefaults
import VCamBridge
import VCamControl

/// Belongs to no scene: the text lives in `UniState.subtitle`, and the style and placement are
/// stored globally so that every scene shows it. Unlike a scene text object, whose on-screen
/// width is fixed by the user, a subtitle keeps its glyph size steady while the text changes.
@MainActor
enum SubtitleTextObject {
    /// The text is excluded: the subtitle key owns it. The placement is stored as the
    /// glyph scale plus anchors, because the box itself changes with every utterance.
    fileprivate struct Style: Codable {
        /// Fills in the default placement, which depends on the canvas size
        @MainActor init(configuration: TextObjectConfiguration, scale: Double? = nil, centerX: Double? = nil, bottomY: Double? = nil) {
            self.configuration = configuration
            self.configuration.text = ""
            self.scale = scale ?? TextObjectPlacement.defaultScale(fontSize: configuration.fontSize)
            self.centerX = centerX ?? 0
            self.bottomY = bottomY ?? defaultBottomY
        }

        var configuration: TextObjectConfiguration
        var scale: Double // On-screen pixels per bitmap pixel
        var centerX: Double
        var bottomY: Double
    }

    private static var observer: (any NSObjectProtocol)?
    private static var pendingUpdate: Task<Void, Never>?
    private static var isStyleEditorOpen = false

    /// A scene rebuild drops the subtitle's renderer along with the others, so this recreates
    /// the subtitle from the saved style instead of updating what was there.
    static func reapply() {
        subscribeIfNeeded()
        recreate()
    }

    // The bitmap carries the outline and shadow padding around the glyphs, so the visible
    // text sits noticeably higher than the region's bottom edge
    private static let defaultBottomY = -0.47

    private static var current: (object: SceneObject, payload: VCamScene.Text)? {
        guard let object = SceneObjectManager.shared.subtitleObject, case let .text(payload) = object.type else { return nil }
        return (object, payload)
    }

    /// Works before any text was typed
    static func showStyleEditor() {
        var configuration = current?.payload.configuration ?? loadStyle()?.configuration ?? TextObjectPreset.subtitleDefault
        // The toolbar field owns the text, so it is the one the editor starts from
        configuration.text = UniState.shared.subtitle
        let placement = TextPlacementSupport(hint: .subtitleDragHint, setEditing: setEditing, reset: resetPlacement)
        TextRenderer.showPreferences(configuration: configuration, allowsEmptyText: true, resetConfiguration: TextObjectPreset.subtitleDefault, placement: placement) { configuration in
            if current != nil, !configuration.text.isEmpty {
                apply(configuration)
                persistStyle()
            } else {
                persist(configuration: configuration)
            }
            // Setting the text also creates or removes the object
            UniState.shared.subtitle = configuration.text
        }
    }

    /// The subtitle stays locked so that arranging other objects can't grab it; its editor frees
    /// it for as long as that window is open
    private static func setEditing(_ isEditing: Bool) {
        isStyleEditorOpen = isEditing
        SceneObjectManager.shared.setLocked(!isEditing, id: SceneObject.subtitleID)
    }

    /// What's on screen when the subtitle is showing, so that a drag in the app is not undone
    static var style: SceneObjectControl.SubtitleStyle {
        persistStyle()
        let style = loadStyle() ?? Style(configuration: TextObjectPreset.subtitleDefault)
        return .init(
            configuration: style.configuration,
            x: style.centerX,
            bottomY: style.bottomY,
            size: style.scale / TextObjectPlacement.defaultScale(fontSize: style.configuration.fontSize)
        )
    }

    private static let placementAnimation = AnimationSlot()

    /// Moves the bitmap as a drag does, and rasterizes at the final size when it arrives
    static func animateStyle(_ style: SceneObjectControl.SubtitleStyle, animation: ControlAnimation) async {
        let start = self.style
        var restyled = style
        restyled.x = start.x
        restyled.bottomY = start.bottomY
        restyled.size = start.size
        setStyle(restyled)

        let finished = await placementAnimation.run(animation) { progress in
            func value(_ from: Double, _ to: Double) -> Double { from + (to - from) * progress }
            guard let current, let renderer = RenderTextureManager.shared.textRenderer(id: current.object.id) else { return }
            // From the bitmap rather than the last frame's box, since the text can change on the way
            let size = renderer.size * (value(start.size, style.size) / start.size) / MainTexture.shared.canvasSize
            SceneObjectManager.shared.mutate(id: current.object.id) {
                $0.placement = .init(
                    origin: .init(x: value(start.x, style.x), y: value(start.bottomY, style.bottomY) + size.height / 2),
                    size: size
                )
            }
        }
        if finished {
            setStyle(style)
        }
    }

    static func setStyle(_ style: SceneObjectControl.SubtitleStyle) {
        placementAnimation.cancel()
        let style = Style(
            configuration: style.configuration,
            scale: style.size * TextObjectPlacement.defaultScale(fontSize: style.configuration.fontSize),
            centerX: style.x,
            bottomY: style.bottomY
        )
        save(style)
        if !restyleShown(style) {
            recreate()
        }
    }

    /// Re-rasterizes the subtitle on screen rather than recreating it: a new texture shows
    /// nothing until its first write, so the subtitle would vanish for a frame, while the shown
    /// one stays until the new pixels replace it
    private static func restyleShown(_ style: Style) -> Bool {
        guard let current, let renderer = RenderTextureManager.shared.textRenderer(id: current.object.id) else { return false }
        let layout = layout(of: style, text: current.payload.configuration.text)
        renderer.layout = layout
        if let shownPlacement = current.object.placement {
            RenderTextureManager.shared.holdPlacement(shownPlacement, id: current.object.id)
        }
        var object = current.object
        object.type = .text(state: .init(region: .init(rect: region(of: style, bitmapSize: renderer.size)), configuration: layout.configuration))
        SceneObjectManager.shared.addSubtitle(object)
        return true
    }

    private static func layout(of style: Style, text: String) -> TextRenderer.Layout {
        var configuration = style.configuration
        configuration.text = text
        let scale = TextObjectPlacement.normalizedScale(style.scale, fontSize: configuration.fontSize)
        configuration.wrapCharacters = TextObjectPlacement.wrapCharacters(forScale: scale, fontSize: configuration.fontSize)
        return .init(configuration: configuration, displayScale: scale)
    }

    /// Centered on the stored x, standing on the stored bottom edge
    private static func region(of style: Style, bitmapSize: CGSize) -> CGRect {
        let size = bitmapSize / MainTexture.shared.canvasSize
        return .init(origin: .init(x: style.centerX, y: style.bottomY + size.height / 2), size: size)
    }

    private static func resetPlacement() {
        if let style = loadStyle() {
            save(Style(configuration: style.configuration))
        }
        recreate()
    }

    private static func recreate() {
        pendingUpdate?.cancel()
        SceneObjectManager.shared.subtitleObject = nil
        // Stops the old renderer and drops its texture, as an empty text adds no subtitle that replaces them
        RenderTextureManager.shared.remove(id: SceneObject.subtitleID)
        update(text: UniState.shared.subtitle)
    }

    /// Remembers the current style and placement, so they survive scene switches and restarts
    static func persistStyle() {
        guard let current, let renderer = RenderTextureManager.shared.textRenderer(id: current.object.id) else { return }
        let region = current.payload.region.rect
        save(Style(
            configuration: current.payload.configuration,
            scale: renderer.layout.displayScale,
            centerX: region.origin.x,
            bottomY: region.origin.y - region.height / 2
        ))
    }

    /// Stores an edited style while no subtitle is on screen, keeping the saved placement
    private static func persist(configuration: TextObjectConfiguration) {
        let existing = loadStyle()
        save(Style(configuration: configuration, scale: existing?.scale, centerX: existing?.centerX, bottomY: existing?.bottomY))
    }

    private static func save(_ style: Style) {
        UserDefaults.standard.set(style, for: .subtitleStyle)
    }

    private static func subscribeIfNeeded() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .subtitleDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                // The field reports every keystroke, and each one rasterizes the bitmap and
                // reallocates the texture, so a burst is coalesced into one
                pendingUpdate?.cancel()
                pendingUpdate = Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    update(text: UniState.shared.subtitle)
                }
            }
        }
    }

    private static func update(text: String) {
        let manager = SceneObjectManager.shared
        guard !text.isEmpty else {
            manager.removeSubtitle()
            return
        }

        if let current {
            guard current.payload.configuration.text != text else { return }
            var configuration = current.payload.configuration
            configuration.text = text
            apply(configuration)
        } else {
            let style = loadStyle() ?? Style(configuration: TextObjectPreset.subtitleDefault)
            let layout = layout(of: style, text: text)
            let renderer = TextRenderer(layout: layout)
            RenderTextureManager.shared.set(renderer, id: SceneObject.subtitleID)
            manager.addSubtitle(.init(
                id: SceneObject.subtitleID,
                name: String(localized: .subtitle),
                type: .text(state: .init(region: .init(rect: region(of: style, bitmapSize: renderer.size)), configuration: layout.configuration)),
                isHidden: false,
                isLocked: !isStyleEditorOpen
            ))
        }
    }

    /// Re-renders with a new configuration while keeping the glyph scale and the bottom
    /// edge, so a longer text wraps and grows instead of shrinking to the previous width
    private static func apply(_ configuration: TextObjectConfiguration) {
        guard let renderer = RenderTextureManager.shared.textRenderer(id: SceneObject.subtitleID) else { return }
        var configuration = configuration
        configuration.wrapCharacters = TextObjectPlacement.wrapCharacters(forScale: renderer.layout.displayScale, fontSize: configuration.fontSize)
        // Broadcast-style: always centered above a fixed bottom edge, regardless of alignment
        SceneObjectManager.shared.applyText(configuration, id: SceneObject.subtitleID, horizontal: .center, vertical: .bottom)
        SceneObjectManager.shared.configure(SceneObject.subtitleID)
    }

    private static func loadStyle() -> Style? {
        UserDefaults.standard.value(for: .subtitleStyle)
    }
}

extension SubtitleTextObject.Style: UserDefaultsJSONValue {}

private extension UserDefaults.Key {
    static var subtitleStyle: UserDefaults.Key<SubtitleTextObject.Style?> { .init("vc_message_style", default: nil) }
}

extension SceneObjectManager {
    /// The subtitle lives outside the scenes, so nothing is persisted here.
    func addSubtitle(_ object: SceneObject) {
        subtitleObject = object
        configure(object.id)
    }

    func removeSubtitle() {
        guard let object = subtitleObject else { return }
        subtitleObject = nil
        RenderTextureManager.shared.remove(id: object.id)
    }
}
