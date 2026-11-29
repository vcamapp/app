import SwiftUI
import VCamEntity
import VCamBridge
import VCamControl
import VCamData
import VCamLogger
import AVFoundation
import ScreenCaptureKit

@MainActor
@Observable
public final class SceneObjectManager {
    public static let shared = SceneObjectManager()

    public var objects: [SceneObject] = VCamSceneDataStore.defaultObjects
    /// The subtitle overlays every scene, so it is kept out of the scene's object list.
    public internal(set) var subtitleObject: SceneObject?
    @ObservationIgnored private var loadGeneration = 0
    /// `loadObjects` is in progress and `objects` does not yet hold the scene
    @ObservationIgnored private(set) var isLoading = false
    /// Objects in the middle of a fade. Not saved, since a fade ends by changing `isHidden`
    @ObservationIgnored private var fadingOpacities: [Int32: Float] = [:]

    private init() {
        NotificationCenter.default.addObserver(
            forName: .screenResolutionDidChange,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                SceneObjectManager.shared.rasterizeForOutputSize()
            }
        }
    }

    private var allObjects: [SceneObject] {
        subtitleObject.map { objects + [$0] } ?? objects
    }

    /// Text and web pages are rasterized for the pixels they occupy in the output; the others
    /// author their bitmap at their own resolution and are unaffected.
    private func rasterizeForOutputSize() {
        for object in allObjects {
            switch object.type {
            case .text:
                configure(object)
            case .web:
                fitWebCaptureToOutput(object)
            default:
                continue
            }
        }
    }

    private func fitWebCaptureToOutput(_ object: SceneObject) {
        guard case let .web(web) = object.type,
              let renderer = RenderTextureManager.shared.drawer(id: object.id) as? WebRenderer else { return }
        renderer.outputPixelWidth = (web.region.width * MainTexture.shared.size.width).rounded()
    }

    /// Runs several times per composited frame, so it avoids `allObjects`: combining the
    /// arrays would retain every object to find one.
    public func object(byId id: Int32) -> SceneObject? {
        if let object = objects.find(byId: id) { return object }
        return subtitleObject?.id == id ? subtitleObject : nil
    }

    public func add(_ object: SceneObject) {
        Logger.log("")
        configure(object)
        objects.append(object)
        persistScene()
    }

    /// The scene JSON stores the whole state, so a failed save only leaves the disk stale
    /// until the next successful one.
    private func persistScene() {
        do {
            try SceneManager.shared.saveCurrentSceneAndObjects()
        } catch {
            Logger.error(error)
        }
    }

    func configure(_ object: SceneObject) {
        uniDebugLog("SceneObjectManager.configure: \(object)")
        switch object.type {
        case .avatar:
            applyAvatarState(object)
        case let .image(image):
            let sceneId = SceneManager.shared.currentSceneId
            do {
                image.url = try VCamSceneDataStore(sceneId: sceneId).copyData(fromURL: image.url)
            } catch {
                // Keep referencing the source file so that the object still renders in this session
                Logger.error(error)
            }

            let canvasSize = MainTexture.shared.canvasSize

            if image.size == .zero { // Migration from v0.6.3 and below & change the aspect ratio
                image.size = NSImage(contentsOf: image.url)?.size ?? .init(width: 800, height: 800)
                image.size = image.size / canvasSize
            }

            // The offset sentinel asks textureRect to place the object for the first time
            let region: CGRect = image.isPlaced
                ? .init(origin: .init(x: CGFloat(image.offset.x), y: CGFloat(image.offset.y)), size: image.size)
                : .init(origin: .zero, size: .invalid)
            let placement = addTexture(
                object.id,
                region: region,
                textureSize: canvasSize * image.size
            )
            image.offset = .init(x: Float(placement.origin.x), y: Float(placement.origin.y))
            image.size = placement.size
        case .video, .screen, .videoCapture, .web:
            guard let texture = object.type.croppableTexture else { break }
            texture.region = addTexture(object.id, region: texture.region, crop: texture.crop, textureSize: texture.textureSize)
            fitWebCaptureToOutput(object)
        case let .text(text):
            let canvasSize = MainTexture.shared.canvasSize
            if let renderer = RenderTextureManager.shared.textRenderer(id: object.id),
               let scale = TextObjectPlacement.scale(region: text.region, layoutSize: renderer.layoutSize) {
                renderer.setScale(display: scale, render: MainTexture.shared.renderScale)
            }
            let drawer = RenderTextureManager.shared.drawer(id: object.id)
            let textureSize = drawer?.size ?? canvasSize * text.region.size
            text.region = addTexture(object.id, region: text.region, textureSize: textureSize, allocationSize: drawer?.textureSize)
        case let .wind(wind):
            let direction = wind.direction
            let scale = UniBridge.windDirectionScale
            UniBridge.shared.addWind([object.id, Int32(direction.x * scale), Int32(direction.y * scale), Int32(direction.z * scale)])
        }
    }

    /// The avatar is the one object the engine owns, so its visibility has to reach it
    private func applyAvatarState(_ object: SceneObject) {
        guard case .avatar = object.type else { return }
        UniBridge.shared.avatarHidden(object.isHidden)
    }

    /// Text re-rasterizes at its new size so that the glyphs stay crisp instead of a bitmap drawn
    /// for another size being scaled.
    public func didEditGeometry(_ object: SceneObject) {
        if case .text = object.type {
            configure(object)
        }
        fitWebCaptureToOutput(object)
        persistScene()
    }

    /// Keeps the glyph scale and grows the object from the anchored edges, instead of refitting
    /// the text into the box it happened to have.
    func applyText(_ configuration: TextObjectConfiguration, to object: SceneObject, payload: SceneObject.Text, horizontal: TextObjectPlacement.HorizontalAnchor, vertical: TextObjectPlacement.VerticalAnchor) {
        guard let renderer = RenderTextureManager.shared.textRenderer(id: object.id) else { return }
        let shownPlacement = object.type.normalizedPlacement
        renderer.layout = .init(configuration: configuration, displayScale: renderer.layout.displayScale)
        if let shownPlacement {
            RenderTextureManager.shared.holdPlacement(shownPlacement, id: object.id)
        }
        payload.configuration = configuration
        payload.region = TextObjectPlacement.region(bitmapSize: renderer.size, anchoredTo: payload.region, horizontal: horizontal, vertical: vertical)
    }

    /// Grows the object from the edge its text is aligned to
    func updateText(_ configuration: TextObjectConfiguration, of object: SceneObject, payload: SceneObject.Text) {
        applyText(configuration, to: object, payload: payload, horizontal: configuration.horizontalAnchor, vertical: configuration.verticalAnchor)
        update(object)
    }

    /// Re-registers the type-specific resources (image copies, render textures, wind, ...) that
    /// the object now points at.
    public func update(_ object: SceneObject) {
        configure(object)
        didChange(object)
    }

    public func replaceRenderer(_ renderer: any RenderTextureRenderer, of object: SceneObject) {
        guard let texture = object.type.croppableTexture else { return }
        RenderTextureManager.shared.set(renderer, id: object.id)
        texture.textureSize = renderer.size
        texture.region.size.scaleToFit(size: texture.textureSize)
        texture.crop = renderer.cropRect
        renderer.filter = texture.filter
        update(object)
    }

    /// The object types hold their state in reference types, so a change made through them stays
    /// invisible to Observation until it's pushed back here.
    public func didChange(_ object: SceneObject) {
        fitWebCaptureToOutput(object)
        objects.update(object)
        persistScene()
    }

    /// Read by the compositor every frame
    public func opacity(ofId id: Int32) -> Float {
        fadingOpacities[id] ?? 1
    }

    func isFading(id: Int32) -> Bool {
        fadingOpacities[id] != nil
    }

    func setFadingOpacity(_ opacity: Float?, id: Int32) {
        fadingOpacities[id] = opacity
    }

    public func setHidden(_ isHidden: Bool, id: Int32) {
        updateState(id) { $0.isHidden = isHidden }
        (RenderTextureManager.shared.drawer(id: id) as? VideoFileRenderer)?.isObjectHidden = isHidden
    }

    public func setLocked(_ isLocked: Bool, id: Int32) {
        updateState(id) { $0.isLocked = isLocked }
    }

    /// Leaves the type-specific resources untouched, unlike `update(_:)`.
    private func updateState(_ id: Int32, _ change: (inout SceneObject) -> Void) {
        if var object = objects.find(byId: id) {
            change(&object)
            applyAvatarState(object)
            didChange(object)
        } else if var object = subtitleObject, object.id == id {
            // The subtitle lives outside the scenes, so nothing is persisted
            change(&object)
            subtitleObject = object
        }
    }

    public func canRemove(byId id: Int32) -> Bool {
        switch id {
        case SceneObject.avatarID: false // The avatar is what the scene is built around
        case SceneObject.subtitleID: false // The subtitle is removed by clearing its text
        default: true
        }
    }

    public func remove(byId id: Int32) {
        // The subtitle is not in `objects`, so it can't be reached from here
        guard let object = objects.find(byId: id) else {
            return
        }
        remove(object)
    }

    private func remove(_ object: SceneObject) {
        Logger.log("\(object.type)")
        guard canRemove(byId: object.id) else { return }

        // Persist before touching any state, so that a failed save can't leave the saved scene
        // referencing the data files deleted below
        var newObjects = objects
        newObjects.remove(byId: object.id)
        do {
            try SceneManager.shared.saveCurrentScene(objects: newObjects)
        } catch {
            Logger.error(error)
            return
        }
        objects = newObjects

        switch object.type {
        case .avatar: ()
        case .wind:
            UniBridge.shared.removeWind([object.id])
        case let .image(image):
            RenderTextureManager.shared.remove(id: object.id)
            VCamSceneDataStore(sceneId: SceneManager.shared.currentSceneId).removeManagedDataIfNeeded(at: image.url)
        case let .video(video):
            RenderTextureManager.shared.remove(id: object.id)
            VCamSceneDataStore(sceneId: SceneManager.shared.currentSceneId).removeManagedDataIfNeeded(at: video.url)
        case .screen, .videoCapture, .web, .text:
            RenderTextureManager.shared.remove(id: object.id)
        }
    }

    public func move(byId id: Int32, up: Bool) {
        Logger.log("\(id), \(up)")
        if objects.move(byId: id, up: up) {
            persistScene()
        }
    }

    public func moveToBack(id: Int32) {
        guard let index = objects.index(ofId: id) else {
            return
        }
        Logger.log("\(index)")

        let element = objects.remove(at: index)
        objects.insert(element, at: 0)
        persistScene()
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        Logger.log("\(source), \(destination)")
        objects.move(fromOffsets: source, toOffset: destination)
        persistScene()
    }

    public func dispose() {
        UniBridge.shared.removeAllWinds()
        objects = objects.filter { $0.id == SceneObject.avatarID }
        // The subtitle's renderer goes with the rest, so it can't be left pointing at one
        subtitleObject = nil
        RenderTextureManager.shared.removeAll()
    }

    /// Returns the canvas-relative placement. `allocationSize` is the texture's pixel size when it
    /// intentionally differs from the on-canvas size (a supersampled text)
    private func addTexture(_ id: Int32, region: CGRect, crop: CGRect = .unit, textureSize: CGSize, allocationSize: CGSize? = nil) -> CGRect {
        let canvasSize = MainTexture.shared.canvasSize
        let rect = textureRect(region: region, crop: crop, textureSize: textureSize)
        let allocation = allocationSize ?? rect.size
        RenderTextureManager.shared.allocateTexture(id: id, width: Int(allocation.width), height: Int(allocation.height))
        return CGRect(
            x: rect.origin.x / canvasSize.width,
            y: rect.origin.y / canvasSize.height,
            width: rect.width / canvasSize.width,
            height: rect.height / canvasSize.height
        )
    }

    /// The object's placement in canvas pixels, rounded to whole pixels as the texture is
    private func textureRect(region: CGRect, crop: CGRect, textureSize: CGSize) -> CGRect {
        let canvasSize = MainTexture.shared.canvasSize
        uniDebugLog("textureRect: r\(region), c\(crop), s\(canvasSize)")

        // The crop is a unit rect, so convert it to pixels to give fitSize the real aspect ratio
        let cropPixelSize = CGSize(width: crop.width * textureSize.width, height: crop.height * textureSize.height)
        let estimatedSize = fitSize(cropPixelSize, regionSize: region.size)

        return CGRect(
            x: (canvasSize.width * region.origin.x).rounded(.towardZero),
            y: (canvasSize.height * region.origin.y).rounded(.towardZero),
            width: estimatedSize.width.rounded(.towardZero),
            height: estimatedSize.height.rounded(.towardZero)
        )
    }

    private func fitSize(_ size: CGSize, regionSize: CGSize) -> CGSize {
        let canvasSize = MainTexture.shared.canvasSize

        // A texture without a size has no aspect ratio to keep, and dividing by it gives NaN, which traps the Int conversion of the allocation
        guard size.width > 0, size.height > 0 else {
            return regionSize.width < 0 ? canvasSize * 0.8 : canvasSize * regionSize
        }

        if regionSize.width < 0 { // Can't compare with .invalid, so determine based on whether it's less than 0
            var fittedSize = canvasSize * 0.8
            fittedSize.scaleToFit(size: size)
            return fittedSize
        }

        let estimatedWidth = canvasSize.width * regionSize.width
        return .init(width: estimatedWidth, height: estimatedWidth * size.height / size.width)
    }
}

extension SceneObjectManager {
    func loadObjects(_ scene: VCamScene) async {
        // Abandon this load when a newer one starts while awaiting screen capture creation
        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = true
        // A newer load that took over clears the flag itself when it finishes
        defer { if generation == loadGeneration { isLoading = false } }

        let dataStore = VCamSceneDataStore(sceneId: scene.id)

        RenderTextureManager.shared.removeAll()
        UniBridge.shared.removeAllWinds()

        self.objects = []
        var availableContent: SCShareableContent?
        var availableContentError: (any Error)?

        for object in scene.objects {
            let sceneObject = object.sceneObject(dataStore: dataStore)
            switch object.type {
            case let .avatar(avatar, zoom, _):
                Logger.log("load avatar \(avatar == .zero)")
                if avatar == .zero {
                    CameraControl.resetCamera()
                } else {
                    UniBridge.shared.objectAvatarTransform([
                        avatar.position.x, avatar.position.y, avatar.position.z,
                        avatar.rotation.x, avatar.rotation.y, avatar.rotation.z,
                        zoom ?? 1,
                    ])
                }
            case .image:
                if case let .image(image) = sceneObject.type {
                    RenderTextureManager.shared.set(Self.makeRenderer(image), id: object.id)
                    configure(sceneObject)
                }
            case .video:
                if case let .video(video) = sceneObject.type {
                    RenderTextureManager.shared.set(Self.makeRenderer(video, isObjectHidden: sceneObject.isHidden), id: object.id)
                    configure(sceneObject)
                }
            case let .screen(id, state):
                do {
                    if availableContent == nil, availableContentError == nil {
                        do {
                            availableContent = try await ScreenRecorder.availableContent()
                        } catch {
                            availableContentError = error
                        }
                    }
                    if let availableContentError {
                        throw availableContentError
                    }
                    guard let availableContent else { continue }
                    let recorder = try await ScreenRecorder.create(
                        id: id,
                        screenCapture: state,
                        availableContent: availableContent
                    )
                    guard generation == loadGeneration else { return }
                    RenderTextureManager.shared.set(recorder, id: object.id)
                    configure(sceneObject)
                } catch {
                    guard generation == loadGeneration else { return }
                    Logger.log("Failed to create ScreenRecorder: \(error.localizedDescription)")
                }
            case .captureDevice:
                if case let .videoCapture(videoCapture) = sceneObject.type,
                   let drawer = try? Self.makeRenderer(videoCapture) {
                    RenderTextureManager.shared.set(drawer, id: object.id)
                }
                configure(sceneObject)
            case .web:
                if case let .web(web) = sceneObject.type {
                    RenderTextureManager.shared.set(Self.makeRenderer(web), id: object.id)
                    configure(sceneObject)
                }
            case let .text(state):
                // Measured first, so the only rasterization happens at the stored region's size
                let scale = TextObjectPlacement.scale(region: state.region.rect, layoutSize: TextRenderer.measure(state.configuration))
                    ?? TextObjectPlacement.fittedDefaultScale(of: state.configuration)
                RenderTextureManager.shared.set(TextRenderer(layout: .init(configuration: state.configuration, displayScale: scale)), id: object.id)
                configure(sceneObject)
            case .wind:
                configure(sceneObject)
            }
            objects.append(sceneObject)
        }

        Logger.log("finish loadObjects")
        // The scene rebuild dropped every object, including the scene-independent subtitle
        SubtitleTextObject.reapply()
        await RenderTextureManager.shared.waitForStaticTextures(timeout: .seconds(1))
    }
}

extension SceneObjectManager {
    @discardableResult
    public func addImage(url: URL) -> Int32 {
        let renderer = ImageRenderer(imageURL: url, filter: nil)
        let id = RenderTextureManager.shared.add(renderer)
        add(.init(id: id, type: .image(.init(url: url, size: renderer.size / MainTexture.shared.canvasSize, filter: nil)), isHidden: false, isLocked: false))
        return id
    }

    /// Takes a copy of the file, so the caller can remove it afterward
    /// - Throws: `VideoFileRenderer.LoadError` when the file can't be played
    @discardableResult
    public func addVideo(url: URL, isLooping: Bool, isMuted: Bool) async throws -> Int32 {
        let size = try await VideoFileRenderer.size(of: url)
        let storedURL = try VCamSceneDataStore(sceneId: SceneManager.shared.currentSceneId).copyDataKeepingExtension(fromURL: url)
        let video = SceneObject.Video(url: storedURL, isLooping: isLooping, isMuted: isMuted, textureSize: size)
        let id = RenderTextureManager.shared.add(Self.makeRenderer(video, isObjectHidden: false))
        add(.init(id: id, type: .video(video), isHidden: false, isLocked: false))
        return id
    }

    public func setVideoOptions(of object: SceneObject, isLooping: Bool? = nil, isMuted: Bool? = nil) {
        guard case let .video(video) = object.type else { return }
        let renderer = RenderTextureManager.shared.drawer(id: object.id) as? VideoFileRenderer
        if let isLooping {
            video.isLooping = isLooping
            renderer?.isLooping = isLooping
        }
        if let isMuted {
            video.isMuted = isMuted
            renderer?.isMuted = isMuted
        }
        didChange(object)
    }

    private static func makeRenderer(_ image: SceneObject.Image) -> ImageRenderer {
        ImageRenderer(imageURL: image.url, filter: image.filter)
    }

    private static func makeRenderer(_ videoCapture: SceneObject.VideoCapture) throws -> CaptureDeviceRenderer {
        let device = try AVCaptureDevice(uniqueID: videoCapture.id).orThrow(NSError.vcam(message: "capture device not found"))
        let renderer = try CaptureDeviceRenderer(device: device, cropRect: videoCapture.crop)
        renderer.filter = videoCapture.filter
        return renderer
    }

    private static func makeRenderer(_ web: SceneObject.Web) -> WebRenderer {
        let renderer = WebRenderer(resource: .init(web: web), size: web.textureSize, fps: web.fps, css: web.css, js: web.js)
        renderer.filter = web.filter
        return renderer
    }

    private static func makeRenderer(_ video: SceneObject.Video, isObjectHidden: Bool) -> VideoFileRenderer {
        VideoFileRenderer(
            url: video.url,
            size: video.textureSize,
            cropRect: video.crop,
            isLooping: video.isLooping,
            isMuted: video.isMuted,
            isObjectHidden: isObjectHidden,
            filter: video.filter
        )
    }

    public func addScreenCapture(_ recorder: ScreenRecorder) {
        guard let config = recorder.captureConfig, let screenId = config.id else { return }
        let id = RenderTextureManager.shared.add(recorder)
        add(.init(id: id, type: .screen(.init(id: screenId, captureType: config.captureType.type, textureSize: recorder.size, crop: recorder.cropRect, filter: nil)), isHidden: false, isLocked: false))
    }

    @discardableResult
    public func addText(_ configuration: TextObjectConfiguration) -> Int32 {
        // Glyphs start at a fixed size so that the text reads the same whatever its length;
        // the user scales the object from there
        let renderer = TextRenderer(layout: .init(configuration: configuration, displayScale: TextObjectPlacement.fittedDefaultScale(of: configuration)))
        let id = RenderTextureManager.shared.add(renderer)
        let region = CGRect(origin: .zero, size: renderer.size / MainTexture.shared.canvasSize)
        add(.init(id: id, type: .text(.init(configuration: configuration, region: region)), isHidden: false, isLocked: false))
        return id
    }

    public func addVideoCapture(_ drawer: CaptureDeviceRenderer) {
        let id = RenderTextureManager.shared.add(drawer)
        add(.init(id: id, type: .videoCapture(.init(id: drawer.id, textureSize: drawer.size, crop: drawer.cropRect, filter: nil)), isHidden: false, isLocked: false))
    }

    @discardableResult
    public func addWeb(_ renderer: WebRenderer) -> Int32 {
        let id = RenderTextureManager.shared.add(renderer)
        let (url, path) = renderer.resource.value
        add(.init(id: id, type: .web(.init(url: url, path: path, fps: renderer.fps, css: renderer.css, js: renderer.javaScript, textureSize: renderer.size, crop: renderer.cropRect, filter: nil)), isHidden: false, isLocked: false))
        return id
    }
}

extension SceneObjectManager {
    /// Nothing is shared with the original, so editing or removing either copy leaves the other
    /// one as it was.
    /// nil when the copy could not be made: the avatar, or a capture source that went away
    @discardableResult
    public func duplicate(_ object: SceneObject) async -> Int32? {
        guard let duplicated = await makeDuplicate(of: object) else { return nil }
        add(duplicated)
        return duplicated.id
    }

    private func makeDuplicate(of object: SceneObject) async -> SceneObject? {
        func copy(id: Int32 = .random(in: 0..<Int32.max), type: SceneObject.ObjectType) -> SceneObject {
            .init(id: id, type: type, name: object.name, isHidden: object.isHidden, isLocked: object.isLocked)
        }

        let renderTextureManager = RenderTextureManager.shared
        do {
            switch object.type {
            case .avatar:
                // The avatar is what the scene is built around, so there is only ever one of it
                return nil
            case let .image(image):
                let duplicated = image.copy()
                duplicated.url = try VCamSceneDataStore(sceneId: SceneManager.shared.currentSceneId).duplicateData(at: image.url)
                let id = renderTextureManager.add(Self.makeRenderer(duplicated))
                return copy(id: id, type: .image(duplicated))
            case let .video(video):
                let duplicated = video.copy()
                duplicated.url = try VCamSceneDataStore(sceneId: SceneManager.shared.currentSceneId).duplicateData(at: video.url)
                let id = renderTextureManager.add(Self.makeRenderer(duplicated, isObjectHidden: object.isHidden))
                return copy(id: id, type: .video(duplicated))
            case let .screen(screen):
                let recorder = try await ScreenRecorder.create(id: screen.id, screenCapture: .init(
                    captureType: screen.captureType,
                    texture: screen.sceneRenderTexture
                ))
                let id = renderTextureManager.add(recorder)
                return copy(id: id, type: .screen(screen.copy()))
            case let .videoCapture(videoCapture):
                let id = renderTextureManager.add(try Self.makeRenderer(videoCapture))
                return copy(id: id, type: .videoCapture(videoCapture.copy()))
            case let .web(web):
                let id = renderTextureManager.add(Self.makeRenderer(web))
                return copy(id: id, type: .web(web.copy()))
            case let .text(text):
                // Rasterized at the original's scale so that the copy's glyphs look the same
                let displayScale = renderTextureManager.textRenderer(id: object.id)?.layout.displayScale
                    ?? TextObjectPlacement.fittedDefaultScale(of: text.configuration)
                let id = renderTextureManager.add(TextRenderer(layout: .init(configuration: text.configuration, displayScale: displayScale)))
                return copy(id: id, type: .text(text.copy()))
            case let .wind(wind):
                return copy(type: .wind(wind.copy()))
            }
        } catch {
            Logger.error(error)
            return nil
        }
    }
}
