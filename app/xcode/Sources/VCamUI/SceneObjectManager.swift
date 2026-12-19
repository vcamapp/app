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

    /// The objects of the scene on screen, as the scene itself holds them: a change here is a change of the scene,
    /// which saves itself
    public var objects: [SceneObject] {
        get { SceneManager.shared.currentScene.objects }
        set { SceneManager.shared.updateCurrentScene { $0.objects = newValue } }
    }
    /// The subtitle overlays every scene, so it is kept out of the scene's object list.
    public internal(set) var subtitleObject: SceneObject?
    @ObservationIgnored private var loadGeneration = 0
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

    /// Text, web pages and videos are rasterized for the pixels they occupy in the output; the others
    /// author their bitmap at their own resolution and are unaffected.
    private func rasterizeForOutputSize() {
        for object in allObjects {
            switch object.type {
            case .text:
                configure(object.id)
            case .web, .video:
                fitSourceToOutput(object.id)
            default:
                continue
            }
        }
    }

    private func fitSourceToOutput(_ id: Int32) {
        guard let texture = object(byId: id)?.texture,
              let renderer = RenderTextureManager.shared.drawer(id: id) as? any OutputFittedRenderer else { return }
        renderer.outputPixelWidth = (CGFloat(texture.region.width) * MainTexture.shared.size.width).rounded()
    }

    /// Runs several times per composited frame, so it avoids `allObjects`: combining the
    /// arrays would retain every object to find one.
    public func object(byId id: Int32) -> SceneObject? {
        if let object = objects.find(byId: id) { return object }
        return subtitleObject?.id == id ? subtitleObject : nil
    }

    /// Reaches the scene's objects and the subtitle alike.
    /// - Parameter isLive: For a value that follows a drag, which ``didEditGeometry(id:)`` ends
    public func mutate(id: Int32, isLive: Bool = false, _ change: (inout SceneObject) -> Void) {
        if let index = objects.index(ofId: id) {
            SceneManager.shared.updateCurrentScene(isLive: isLive) { change(&$0.objects[index]) }
        } else if var object = subtitleObject, object.id == id {
            change(&object)
            subtitleObject = object
        }
    }

    public func add(_ object: SceneObject) {
        Logger.log("")
        objects.append(object)
        configure(object.id)
    }

    /// Registers the type-specific resources (render textures, wind, ...) of what the object now holds, and places an
    /// object that has no placement yet
    public func configure(_ id: Int32) {
        guard let object = object(byId: id) else { return }
        uniDebugLog("SceneObjectManager.configure: \(object)")
        RenderTextureManager.shared.drawer(id: id)?.setObjectHidden(object.isHidden)
        switch object.type {
        case .avatar:
            applyAvatarState(object)
        case let .image(_, image):
            let canvasSize = MainTexture.shared.canvasSize

            var size = image.rect.size
            if size == .zero { // Migration from v0.6.3 and below & change the aspect ratio
                let imageSize = currentDataStore.dataURL(of: object).flatMap(NSImage.init(contentsOf:))?.size
                size = (imageSize ?? .init(width: 800, height: 800)) / canvasSize
            }

            // The offset sentinel asks textureRect to place the object for the first time
            let region: CGRect = image.isPlaced
                ? .init(origin: image.rect.origin, size: size)
                : .init(origin: .zero, size: .invalid)
            let placement = addTexture(id, region: region, textureSize: canvasSize * size)
            mutate(id: id) { $0.placement = placement }
        case .video, .screen, .captureDevice, .web:
            guard let texture = object.texture else { break }
            let placement = addTexture(id, region: texture.region.rect, crop: texture.crop.rect, textureSize: texture.textureSize)
            mutate(id: id) { $0.placement = placement }
            fitSourceToOutput(id)
        case let .text(text):
            let canvasSize = MainTexture.shared.canvasSize
            let region = text.region.rect
            if let renderer = RenderTextureManager.shared.textRenderer(id: id),
               let scale = TextObjectPlacement.scale(region: region, layoutSize: renderer.layoutSize) {
                renderer.setScale(display: scale, render: MainTexture.shared.renderScale)
            }
            let drawer = RenderTextureManager.shared.drawer(id: id)
            let textureSize = drawer?.size ?? canvasSize * region.size
            let placement = addTexture(id, region: region, textureSize: textureSize, allocationSize: drawer?.textureSize)
            mutate(id: id) { $0.placement = placement }
        case let .wind(wind):
            AvatarBackends.current.addWind(id: id, direction: wind.rotation.simd3)
        }
    }

    private var currentDataStore: VCamSceneDataStore {
        VCamSceneDataStore(sceneId: SceneManager.shared.currentSceneId)
    }

    /// The avatar is the one object the engine owns, so its visibility has to reach it
    private func applyAvatarState(_ object: SceneObject) {
        guard case .avatar = object.type else { return }
        AvatarBackends.current.setAvatarHidden(object.isHidden)
    }

    /// Ends the live edit that moved or resized the object
    public func didEditGeometry(id: Int32) {
        SceneManager.shared.finishLiveEdit()
        applyEditedGeometry(id: id)
    }

    /// Text re-rasterizes at its new size so that the glyphs stay crisp instead of a bitmap drawn
    /// for another size being scaled.
    func applyEditedGeometry(id: Int32) {
        guard let object = object(byId: id) else { return }
        if case .text = object.type {
            configure(id)
        }
        fitSourceToOutput(id)
        if id == SceneObject.subtitleID {
            // The subtitle belongs to no scene, so its placement is stored with its style
            SubtitleTextObject.persistStyle()
        }
    }

    /// Keeps the glyph scale and grows the object from the anchored edges, instead of refitting
    /// the text into the box it happened to have.
    func applyText(_ configuration: TextObjectConfiguration, id: Int32, horizontal: TextObjectPlacement.HorizontalAnchor, vertical: TextObjectPlacement.VerticalAnchor) {
        guard let object = object(byId: id), case let .text(text) = object.type,
              let renderer = RenderTextureManager.shared.textRenderer(id: id) else { return }
        renderer.layout = .init(configuration: configuration, displayScale: renderer.layout.displayScale)
        if let shownPlacement = object.placement {
            RenderTextureManager.shared.holdPlacement(shownPlacement, id: id)
        }
        let region = TextObjectPlacement.region(bitmapSize: renderer.size, anchoredTo: text.region.rect, horizontal: horizontal, vertical: vertical)
        mutate(id: id) { $0.type = .text(state: .init(region: .init(rect: region), configuration: configuration)) }
    }

    /// Grows the object from the edge its text is aligned to
    public func updateText(_ configuration: TextObjectConfiguration, id: Int32) {
        applyText(configuration, id: id, horizontal: configuration.horizontalAnchor, vertical: configuration.verticalAnchor)
        configure(id)
    }

    /// Shows what `renderer` renders in place of the object's source. `retype` names the new source in the object,
    /// given the texture the renderer was fitted into
    public func replaceRenderer(_ renderer: any RenderTextureRenderer, id: Int32, retype: (VCamScene.RenderTexture) -> VCamScene.ObjectType) {
        guard var texture = object(byId: id)?.texture else { return }
        RenderTextureManager.shared.set(renderer, id: id)
        texture.width = Float(renderer.size.width)
        texture.height = Float(renderer.size.height)
        var regionSize = texture.region.rect.size
        regionSize.scaleToFit(size: renderer.size)
        texture.region = .init(rect: .init(origin: texture.region.rect.origin, size: regionSize))
        texture.crop = .init(rect: renderer.cropRect)
        renderer.filter = ImageFilter(applying: texture.filter)
        mutate(id: id) { $0.type = retype(texture) }
        configure(id)
    }

    /// Takes a copy of the file, and shows it at its own size where the previous image was
    public func replaceImage(url: URL, id: Int32) throws {
        guard let object = object(byId: id), case let .image(_, image) = object.type else { return }
        let storedURL = try currentDataStore.copyData(fromURL: url)
        let renderer = ImageRenderer(imageURL: storedURL, filter: ImageFilter(applying: image.filter))
        RenderTextureManager.shared.set(renderer, id: id)
        let size = renderer.size / MainTexture.shared.canvasSize
        mutate(id: id) {
            $0.type = .image(id: storedURL.lastPathComponent, state: .init(
                x: image.x, y: image.y, width: Float(size.width), height: Float(size.height), filter: image.filter
            ))
        }
        configure(id)

        // As in `remove(_:)`, the scene on the disk stops naming the previous file before it is deleted
        do {
            try SceneManager.shared.save()
            removeDataIfUnused(of: object)
        } catch {
            Logger.error(error)
        }
    }

    /// Deletes the file `object` showed, unless an object of the scene still shows it: a file picked from the
    /// scene's own folder is used where it is, so two objects can name one file
    private func removeDataIfUnused(of object: SceneObject) {
        guard let url = currentDataStore.dataURL(of: object),
              !objects.contains(where: { currentDataStore.dataURL(of: $0) == url }) else { return }
        currentDataStore.removeManagedDataIfNeeded(at: url)
    }

    public func setFilter(_ filter: ImageFilter, id: Int32) {
        let filter = ImageFilter(applying: filter.configuration)
        RenderTextureManager.shared.drawer(id: id)?.filter = filter
        mutate(id: id) { $0.filter = filter?.configuration }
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
        mutate(id: id) { $0.isHidden = isHidden }
        if let object = object(byId: id) {
            applyAvatarState(object)
        }
        RenderTextureManager.shared.drawer(id: id)?.setObjectHidden(isHidden)
    }

    public func setLocked(_ isLocked: Bool, id: Int32) {
        mutate(id: id) { $0.isLocked = isLocked }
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

        // The scene on the disk must stop naming the data files before they are deleted below, so the object stays
        // when that can't be written
        let previousObjects = objects
        objects.remove(byId: object.id)
        do {
            try SceneManager.shared.save()
        } catch {
            Logger.error(error)
            objects = previousObjects
            return
        }

        switch object.type {
        case .avatar: ()
        case .wind:
            AvatarBackends.current.removeWind(id: object.id)
        case .image, .video:
            RenderTextureManager.shared.remove(id: object.id)
            removeDataIfUnused(of: object)
        case .screen, .captureDevice, .web, .text:
            RenderTextureManager.shared.remove(id: object.id)
        }
    }

    public func move(byId id: Int32, up: Bool) {
        Logger.log("\(id), \(up)")
        objects.move(byId: id, up: up)
    }

    public func moveToBack(id: Int32) {
        guard let index = objects.index(ofId: id) else {
            return
        }
        Logger.log("\(index)")

        var objects = objects
        objects.insert(objects.remove(at: index), at: 0)
        self.objects = objects
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        Logger.log("\(source), \(destination)")
        var objects = objects
        objects.move(fromOffsets: source, toOffset: destination)
        self.objects = objects
    }

    /// Lets go of what shows the objects. The scene keeps them, so loading it brings them back
    public func dispose() {
        AvatarBackends.current.removeAllWinds()
        // The subtitle's renderer goes with the rest, so it can't be left pointing at one
        subtitleObject = nil
        RenderTextureManager.shared.removeAll()
    }

    /// Returns the canvas-relative placement. `allocationSize` is the texture's pixel size when it
    /// intentionally differs from the on-canvas size (a supersampled text)
    private func addTexture(_ id: Int32, region: CGRect, crop: CGRect = .unit, textureSize: CGSize, allocationSize: CGSize? = nil) -> CGRect {
        let canvasSize = MainTexture.shared.canvasSize
        let rect = Self.textureRect(region: region, crop: crop, textureSize: textureSize, canvasSize: canvasSize)
        let allocation = allocationSize ?? rect.size
        RenderTextureManager.shared.allocateTexture(id: id, size: allocation)
        return CGRect(
            x: rect.origin.x / canvasSize.width,
            y: rect.origin.y / canvasSize.height,
            width: rect.width / canvasSize.width,
            height: rect.height / canvasSize.height
        )
    }

    /// The object's placement in canvas pixels, rounded to whole pixels as the texture is.
    /// The region is stored as 32-bit floats, so a whole pixel can come back slightly short of itself.
    /// Rounding down would then move and shrink the object by a pixel each time it is set up
    static func textureRect(region: CGRect, crop: CGRect, textureSize: CGSize, canvasSize: CGSize) -> CGRect {
        uniDebugLog("textureRect: r\(region), c\(crop), s\(canvasSize)")

        // The crop is a unit rect, so convert it to pixels to give fitSize the real aspect ratio
        let cropPixelSize = CGSize(width: crop.width * textureSize.width, height: crop.height * textureSize.height)
        let estimatedSize = fitSize(cropPixelSize, regionSize: region.size, canvasSize: canvasSize)

        return CGRect(
            x: (canvasSize.width * region.origin.x).rounded(),
            y: (canvasSize.height * region.origin.y).rounded(),
            width: estimatedSize.width.rounded(),
            height: estimatedSize.height.rounded()
        )
    }

    private static func fitSize(_ size: CGSize, regionSize: CGSize, canvasSize: CGSize) -> CGSize {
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
    /// Builds what shows the objects of the scene on screen. The scene itself stays whole meanwhile, so nothing that
    /// runs during the load can see or save a part of it
    func loadObjects() async {
        // Abandon this load when a newer one starts while awaiting screen capture creation
        loadGeneration &+= 1
        let generation = loadGeneration

        RenderTextureManager.shared.removeAll()
        AvatarBackends.current.removeAllWinds()

        var availableContent: SCShareableContent?
        var availableContentError: (any Error)?

        for object in objects {
            switch object.type {
            case let .avatar(avatar, zoom, _):
                Logger.log("load avatar \(avatar == .zero)")
                if avatar == .zero {
                    CameraControl.resetCamera()
                } else {
                    CameraControl.load(.init(position: avatar.position.simd3, rotation: avatar.rotation.simd3, zoom: zoom ?? 1))
                }
                continue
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
                    // Removed while its capture was being set up
                    guard objects.contains(where: { $0.id == object.id }) else { continue }
                    RenderTextureManager.shared.set(recorder, id: object.id)
                } catch {
                    guard generation == loadGeneration else { return }
                    Logger.log("Failed to create ScreenRecorder: \(error.localizedDescription)")
                    continue
                }
            case let .text(state):
                // Measured first, so the only rasterization happens at the stored region's size
                let scale = TextObjectPlacement.scale(region: state.region.rect, layoutSize: TextRenderer.measure(state.configuration))
                    ?? TextObjectPlacement.fittedDefaultScale(of: state.configuration)
                RenderTextureManager.shared.set(TextRenderer(layout: .init(configuration: state.configuration, displayScale: scale)), id: object.id)
            case .image, .video, .captureDevice, .web:
                if let renderer = makeRenderer(object) {
                    RenderTextureManager.shared.set(renderer, id: object.id)
                }
            case .wind:
                break
            }
            configure(object.id)
        }

        Logger.log("finish loadObjects")
        // The scene rebuild dropped every object's renderer, including the scene-independent subtitle's
        SubtitleTextObject.reapply()
        await RenderTextureManager.shared.waitForStaticTextures(timeout: .seconds(1))
    }

    /// The renderer of the types that are made from the object alone. nil for the others and for a capture device
    /// that went away
    private func makeRenderer(_ object: SceneObject) -> (any RenderTextureRenderer)? {
        let filter = ImageFilter(applying: object.filter)
        switch object.type {
        case .avatar, .screen, .text, .wind:
            return nil
        case .image:
            return currentDataStore.dataURL(of: object).map { ImageRenderer(imageURL: $0, filter: filter) }
        case let .video(_, video):
            return currentDataStore.dataURL(of: object).map {
                VideoFileRenderer(
                    url: $0,
                    size: video.texture.textureSize,
                    cropRect: video.texture.crop.rect,
                    isLooping: video.isLooping,
                    isMuted: video.isMuted,
                    isObjectHidden: object.isHidden,
                    filter: filter
                )
            }
        case let .captureDevice(id, texture):
            guard let device = AVCaptureDevice(uniqueID: id),
                  let renderer = try? CaptureDeviceRenderer(device: device, cropRect: texture.crop.rect) else { return nil }
            renderer.filter = filter
            return renderer
        case let .web(web):
            let renderer = WebRenderer(resource: .init(web: web), size: web.texture.textureSize, fps: web.fps, css: web.css, js: web.js)
            renderer.filter = filter
            return renderer
        }
    }
}

extension SceneObjectManager {
    /// Takes a copy of the file, so the caller can remove it afterward
    @discardableResult
    public func addImage(url: URL) throws -> Int32 {
        let storedURL = try currentDataStore.copyData(fromURL: url)
        let renderer = ImageRenderer(imageURL: storedURL, filter: nil)
        let id = RenderTextureManager.shared.add(renderer)
        add(.init(id: id, type: .image(id: storedURL.lastPathComponent, state: .unplaced(size: renderer.size / MainTexture.shared.canvasSize))))
        return id
    }

    /// Takes a copy of the file, so the caller can remove it afterward
    /// - Throws: `VideoFileRenderer.LoadError` when the file can't be played
    @discardableResult
    public func addVideo(url: URL, isLooping: Bool, isMuted: Bool) async throws -> Int32 {
        let size = try await VideoFileRenderer.size(of: url)
        let storedURL = try currentDataStore.copyDataKeepingExtension(fromURL: url)
        let object = SceneObject(type: .video(id: storedURL.lastPathComponent, state: .init(
            texture: Self.unplacedTexture(size: size, crop: .unit),
            isLooping: isLooping,
            isMuted: isMuted
        )))
        if let renderer = makeRenderer(object) {
            RenderTextureManager.shared.set(renderer, id: object.id)
        }
        add(object)
        return object.id
    }

    public func setVideoOptions(id: Int32, isLooping: Bool? = nil, isMuted: Bool? = nil) {
        guard let object = object(byId: id), case .video(let dataId, var video) = object.type else { return }
        let renderer = RenderTextureManager.shared.drawer(id: id) as? VideoFileRenderer
        if let isLooping {
            video.isLooping = isLooping
            renderer?.isLooping = isLooping
        }
        if let isMuted {
            video.isMuted = isMuted
            renderer?.isMuted = isMuted
        }
        mutate(id: id) { $0.type = .video(id: dataId, state: video) }
    }

    private static func unplacedTexture(size: CGSize, crop: CGRect) -> VCamScene.RenderTexture {
        .init(width: Float(size.width), height: Float(size.height), region: .unplaced, crop: .init(rect: crop), filter: nil)
    }

    public func addScreenCapture(_ recorder: ScreenRecorder) {
        guard let type = Self.screenType(of: recorder, texture: Self.unplacedTexture(size: recorder.size, crop: recorder.cropRect)) else { return }
        add(.init(id: RenderTextureManager.shared.add(recorder), type: type))
    }

    public func replaceScreenCapture(_ recorder: ScreenRecorder, id: Int32) {
        guard let object = object(byId: id) else { return }
        replaceRenderer(recorder, id: id) { Self.screenType(of: recorder, texture: $0) ?? object.type }
    }

    private static func screenType(of recorder: ScreenRecorder, texture: VCamScene.RenderTexture) -> VCamScene.ObjectType? {
        guard let config = recorder.captureConfig, let screenId = config.id else { return nil }
        return .screen(id: screenId, state: .init(captureType: config.captureType.type, texture: texture))
    }

    @discardableResult
    public func addText(_ configuration: TextObjectConfiguration) -> Int32 {
        // Glyphs start at a fixed size so that the text reads the same whatever its length;
        // the user scales the object from there
        let renderer = TextRenderer(layout: .init(configuration: configuration, displayScale: TextObjectPlacement.fittedDefaultScale(of: configuration)))
        let id = RenderTextureManager.shared.add(renderer)
        let region = CGRect(origin: .zero, size: renderer.size / MainTexture.shared.canvasSize)
        add(.init(id: id, type: .text(state: .init(region: .init(rect: region), configuration: configuration))))
        return id
    }

    public func addVideoCapture(_ drawer: CaptureDeviceRenderer) {
        let id = RenderTextureManager.shared.add(drawer)
        add(.init(id: id, type: .captureDevice(id: drawer.id, state: Self.unplacedTexture(size: drawer.size, crop: drawer.cropRect))))
    }

    public func replaceVideoCapture(_ drawer: CaptureDeviceRenderer, id: Int32) {
        replaceRenderer(drawer, id: id) { .captureDevice(id: drawer.id, state: $0) }
    }

    @discardableResult
    public func addWeb(_ renderer: WebRenderer) -> Int32 {
        let id = RenderTextureManager.shared.add(renderer)
        add(.init(id: id, type: Self.webType(of: renderer, texture: Self.unplacedTexture(size: renderer.size, crop: renderer.cropRect))))
        return id
    }

    public func replaceWeb(_ renderer: WebRenderer, id: Int32) {
        replaceRenderer(renderer, id: id) { Self.webType(of: renderer, texture: $0) }
    }

    private static func webType(of renderer: WebRenderer, texture: VCamScene.RenderTexture) -> VCamScene.ObjectType {
        let (url, path) = renderer.resource.value
        return .web(state: .init(url: url, path: path, fps: renderer.fps, css: renderer.css, js: renderer.javaScript, texture: texture))
    }
}

extension SceneObjectManager {
    /// Nothing is shared with the original, so editing or removing either copy leaves the other
    /// one as it was.
    /// nil when the copy could not be made: the avatar, or a capture source that went away
    @discardableResult
    public func duplicate(id: Int32) async -> Int32? {
        guard let object = objects.find(byId: id), let duplicated = await makeDuplicate(of: object) else { return nil }
        add(duplicated)
        return duplicated.id
    }

    /// The copy with what shows it already registered under its ID
    private func makeDuplicate(of object: SceneObject) async -> SceneObject? {
        let sceneId = SceneManager.shared.currentSceneId
        func copy(type: VCamScene.ObjectType) -> SceneObject {
            .init(id: .random(in: 0..<Int32.max), name: object.name, type: type, isHidden: object.isHidden, isLocked: object.isLocked)
        }

        let renderTextureManager = RenderTextureManager.shared
        do {
            let duplicated: SceneObject
            let renderer: (any RenderTextureRenderer)?
            switch object.type {
            case .avatar:
                // The avatar is what the scene is built around, so there is only ever one of it
                return nil
            case let .image(_, image):
                let url = try currentDataStore.duplicateData(at: currentDataStore.dataURL(of: object).orThrow(NSError.vcam(message: "no data")))
                duplicated = copy(type: .image(id: url.lastPathComponent, state: image))
                renderer = makeRenderer(duplicated)
            case let .video(_, video):
                let url = try currentDataStore.duplicateData(at: currentDataStore.dataURL(of: object).orThrow(NSError.vcam(message: "no data")))
                duplicated = copy(type: .video(id: url.lastPathComponent, state: video))
                renderer = makeRenderer(duplicated)
            case let .screen(id, screen):
                duplicated = copy(type: object.type)
                renderer = try await ScreenRecorder.create(id: id, screenCapture: screen)
            case .captureDevice, .web:
                duplicated = copy(type: object.type)
                renderer = makeRenderer(duplicated)
            case let .text(text):
                duplicated = copy(type: object.type)
                // Rasterized at the original's scale so that the copy's glyphs look the same
                let displayScale = renderTextureManager.textRenderer(id: object.id)?.layout.displayScale
                    ?? TextObjectPlacement.fittedDefaultScale(of: text.configuration)
                renderer = TextRenderer(layout: .init(configuration: text.configuration, displayScale: displayScale))
            case .wind:
                return copy(type: object.type)
            }
            guard let renderer else { return nil }
            // A capture takes a while to set up, and the copy belongs to the scene it was asked in
            guard SceneManager.shared.currentSceneId == sceneId else {
                renderer.stopRendering()
                return nil
            }
            renderTextureManager.set(renderer, id: duplicated.id)
            return duplicated
        } catch {
            Logger.error(error)
            return nil
        }
    }
}
