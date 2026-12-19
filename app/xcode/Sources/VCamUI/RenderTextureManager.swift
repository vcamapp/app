import SwiftUI
import VCamBridge
import VCamLogger

@MainActor
public final class RenderTextureManager {
    public static let shared = RenderTextureManager()
    /// The longest side of a texture every supported GPU can make
    static let maximumTextureSide = 16384

    private var recorders: [Int32: any RenderTextureRenderer] = [:]
    private var textures: [Int32: any MTLTexture] = [:]
    /// A new texture holds whatever its memory last held, often the texture of an object the
    /// previous scene freed, and the compositor may read it before its first write is committed.
    /// So it is published only once that write has completed on the GPU.
    private var unwrittenTextures: [Int32: any MTLTexture] = [:]
    private var staticTextureWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    /// Renderers whose pixels outgrew the texture on screen, until a texture of the new size is written
    private var pendingResizes: Set<Int32> = []
    /// Where the texture on screen was drawn before its content changed, see `holdPlacement`
    private var heldPlacements: [Int32: CGRect] = [:]
    /// Frames shown from the source's own surface instead of the object's texture.
    /// The frame before stays alive too, as the GPU may still be reading it when the next one arrives
    private var surfaceContents: [Int32: (current: SurfaceContent, previous: SurfaceContent?)] = [:]
    private let mtlDevice = MTLCreateSystemDefaultDevice()!
    private lazy var surfaceTextureCache: CVMetalTextureCache? = {
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, mtlDevice, nil, &cache)
        return cache
    }()
    // Streaming inputs differ every frame, so intermediate caching only wastes memory
    private lazy var ciContext = CIContext(mtlDevice: mtlDevice, options: [.cacheIntermediates: false, .name: "RenderTextureManager"])
    /// Streams rewrite their texture in place every frame, and Metal orders a write before a read of
    /// the same texture only within one queue, so a reader encodes on this queue to never see a
    /// texture half-written
    public private(set) lazy var commandQueue = mtlDevice.makeCommandQueue()!

    /// Whether anyone sees the composited output: the preview, the virtual camera or a recording.
    /// The output is still composited at `unwatchedFPS` while nobody does, so a source only has to keep up with that
    public var isOutputWatched = true {
        didSet {
            guard isOutputWatched != oldValue else { return }
            for recorder in recorders.values {
                recorder.setOutputWatched(isOutputWatched)
            }
        }
    }

    nonisolated static let unwatchedFPS = 5

    public func add(_ recorder: any RenderTextureRenderer) -> Int32 {
        let id = Int32.random(in: 0..<Int32.max)
        set(recorder, id: id)
        return id
    }

    public func set(_ recorder: any RenderTextureRenderer, id: Int32) {
        uniDebugLog("Set rendertexture: \(id)")
        // The draw callback and the renderer retain each other until it stops, and a replaced
        // renderer would otherwise keep capturing into the same texture
        if let replaced = recorders[id], replaced !== recorder {
            replaced.stopRendering()
        }
        recorders[id] = recorder
        recorder.setOutputWatched(isOutputWatched)
    }

    public func drawer(id: Int32) -> (any RenderTextureRenderer)? {
        recorders[id]
    }

    /// What to draw for an object
    public struct Content {
        /// Holds sRGB-encoded color, premultiplied in that encoding, as Core Image writes it and
        /// as a captured surface stores it. A plain format, so that a reader gets those values
        /// to unpremultiply before decoding them
        public let texture: any MTLTexture
        /// The part of the texture to draw, each side as a fraction of the texture
        public let region: CGRect
        /// Whether row 0 is the top of the content instead of its bottom
        public let isTopDown: Bool
        /// Keeps the texture's pixels from being rewritten. A reader that draws the texture after
        /// this call returns, such as on another thread, holds it until that draw is encoded
        public let backing: AnyObject?
    }

    public func content(id: Int32) -> Content? {
        if let surface = surfaceContents[id]?.current {
            return Content(texture: surface.texture, region: surface.region, isTopDown: true, backing: surface)
        }
        return textures[id].map { Content(texture: $0, region: .unit, isTopDown: false, backing: nil) }
    }

    private final class SurfaceContent {
        let texture: any MTLTexture
        let region: CGRect
        /// Keep the surface mapped for the GPU and unwritten by its source
        let mapping: CVMetalTexture
        let owner: AnyObject

        init(texture: any MTLTexture, region: CGRect, mapping: CVMetalTexture, owner: AnyObject) {
            self.texture = texture
            self.region = region
            self.mapping = mapping
            self.owner = owner
        }
    }

    private func show(_ frame: SurfaceFrame, id: Int32) {
        let width = CVPixelBufferGetWidth(frame.pixelBuffer)
        let height = CVPixelBufferGetHeight(frame.pixelBuffer)
        var mapping: CVMetalTexture?
        guard let surfaceTextureCache, width > 0, height > 0,
              CVMetalTextureCacheCreateTextureFromImage(
                  kCFAllocatorDefault, surfaceTextureCache, frame.pixelBuffer, nil, .bgra8Unorm, width, height, 0, &mapping
              ) == kCVReturnSuccess, let mapping, let texture = CVMetalTextureGetTexture(mapping) else { return }
        let region = CGRect(
            x: frame.region.minX / CGFloat(width), y: frame.region.minY / CGFloat(height),
            width: frame.region.width / CGFloat(width), height: frame.region.height / CGFloat(height)
        )
        let content = SurfaceContent(texture: texture, region: region, mapping: mapping, owner: frame.owner)
        surfaceContents[id] = (content, surfaceContents[id]?.current)
        // Nothing is waiting to be written into the object's texture
        finishResize(id: id)
    }

    /// A new content decides its placement before its pixels exist, and the previous texture stays
    /// on screen until they are written. Drawn at the new placement, that texture would squeeze or
    /// stretch the old content (a longer text shrunk into a shorter one's box), so it keeps the
    /// placement it was drawn at until then. A rescale needs no hold: the same content stretched
    /// to the new size is what it is about to become.
    func holdPlacement(_ placement: CGRect, id: Int32) {
        guard pendingResizes.contains(id), heldPlacements[id] == nil else { return }
        heldPlacements[id] = placement
    }

    /// The canvas-relative placement to draw the texture at instead of the object's own
    public func heldPlacement(id: Int32) -> CGRect? {
        heldPlacements[id]
    }

    private func finishResize(id: Int32) {
        pendingResizes.remove(id)
        heldPlacements.removeValue(forKey: id)
    }

    func textRenderer(id: Int32) -> TextRenderer? {
        guard let renderer = recorders[id] as? TextRenderer, renderer.size.width > 0 else { return nil }
        return renderer
    }

    /// The pixels to keep a content of `size` in, shrunk when it is larger than Metal allows,
    /// which aborts the app instead of failing to make the texture
    static func textureDimensions(for size: CGSize) -> (width: Int, height: Int) {
        let limit = CGFloat(maximumTextureSide)
        let scale = min(limit / max(size.width, size.height, 1), 1)
        func side(_ length: CGFloat) -> Int {
            length.isFinite ? Int(min(max(length * scale, 1), limit)) : 1
        }
        return (side(size.width), side(size.height))
    }

    /// An existing texture of the same size is reused, and a resized one keeps showing the
    /// previous texture until it is written, so that the object does not blink.
    public func allocateTexture(id: Int32, size: CGSize) {
        let (width, height) = Self.textureDimensions(for: size)
        if let texture = unwrittenTextures[id] ?? textures[id], texture.width == width, texture.height == height {
            setRenderTexture(texture, id: id)
            if unwrittenTextures[id] == nil {
                // Written in place into the texture on screen
                finishResize(id: id)
            }
            return
        }
        let wantsMipmap = recorders[id]?.isStaticSource ?? false
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: wantsMipmap
        )
        // renderTarget only for the blit that regenerates the mipmaps
        descriptor.usage = wantsMipmap ? [.shaderRead, .shaderWrite, .renderTarget] : [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let texture = mtlDevice.makeTexture(descriptor: descriptor) else {
            Logger.log("failed to allocate \(width)x\(height) for \(id)")
            finishResize(id: id)
            return
        }
        unwrittenTextures[id] = texture
        setRenderTexture(texture, id: id)
    }

    /// Shrinks an image that is larger than the texture made for it
    private static func fitted(_ image: CIImage) -> CIImage {
        let side = max(image.extent.width, image.extent.height)
        guard side > CGFloat(maximumTextureSide) else { return image }
        let scale = CGFloat(maximumTextureSide) / side
        return image.transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
    }

    private func publishWrittenTexture(_ written: ObjectIdentifier, id: Int32) {
        guard let texture = unwrittenTextures[id], ObjectIdentifier(texture) == written else { return }
        unwrittenTextures.removeValue(forKey: id)
        textures[id] = texture
        finishResize(id: id)
        resumeStaticTextureWaitersIfWritten()
    }

    /// Images and texts each finish writing in their own frame, so a scene shown before they all
    /// have would reveal what an object in front of them is meant to cover.
    /// Streams are not waited for, as their first frame comes whenever the source delivers it.
    func waitForStaticTextures(timeout: Duration) async {
        guard hasUnwrittenStaticTexture else { return }
        let waiter = UUID()
        // A source that never writes must not keep the scene from showing
        let timer = Task {
            try? await Task.sleep(for: timeout)
            staticTextureWaiters.removeValue(forKey: waiter)?.resume()
        }
        await withCheckedContinuation { staticTextureWaiters[waiter] = $0 }
        timer.cancel()
    }

    private var hasUnwrittenStaticTexture: Bool {
        unwrittenTextures.keys.contains { recorders[$0]?.isStaticSource == true }
    }

    private func resumeStaticTextureWaitersIfWritten() {
        guard !hasUnwrittenStaticTexture else { return }
        let waiters = staticTextureWaiters.values
        staticTextureWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func setRenderTexture(_ texture: any MTLTexture, id: Int32) {
        uniDebugLog("setRenderTexture: \(id) in \(recorders.keys)")
        guard let recorder = recorders[id] else {
            uniDebugLog("setRenderTexture: no recorder \(id)")
            return
        }
        Logger.log("\(texture.width)x\(texture.height), \(type(of: recorder))")

        let targetWidth = texture.width
        let targetHeight = texture.height
        let hasMipmaps = texture.mipmapLevelCount > 1

        /// Whether the texture still has the size of what the source delivers. A source that changed
        /// its size stops delivering until the object is set up again for the new one
        func fits(_ size: CGSize) -> Bool {
            if recorder.updateTextureSizeIfNeeded(imageWidth: size.width, imageHeight: size.height) {
                Logger.log("updateTextureSizeIfNeeded")
                // iPhone's screen size initially becomes 0x0, so reconfigure when a texture is retrieved.
                if SceneObjectManager.shared.object(byId: id)?.texture != nil {
                    recorder.disableRenderTexture()
                    Task { @MainActor in
                        SceneObjectManager.shared.mutate(id: id) {
                            $0.texture?.crop = .init(rect: recorder.cropRect)
                            $0.texture?.region = .unplaced
                        }
                        SceneObjectManager.shared.configure(id)
                    }
                    return false
                }
            }

            let croppedSize = CGSize(width: size.width * recorder.cropRect.width, height: size.height * recorder.cropRect.height)
            let (camWidth, camHeight) = Self.textureDimensions(for: croppedSize)
            guard targetWidth != camWidth || targetHeight != camHeight else { return true }
            Logger.log("setRenderTexture change size: \(targetWidth) == \(camWidth), \(targetHeight) == \(camHeight), \(size.width)")
            pendingResizes.insert(id)
            recorder.disableRenderTexture()
            Task { @MainActor in
                self.allocateTexture(id: id, size: croppedSize)
            }
            return false
        }

        recorder.setRenderTexture { [self] image in
            guard fits(image.extent.size) else { return }
            let croppedImage = Self.fitted(recorder.cropped(of: image))
            guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
            ciContext.render(croppedImage, to: texture, commandBuffer: commandBuffer, bounds: croppedImage.extent, colorSpace: .sRGB)
            if surfaceContents[id] != nil {
                // A filter was turned on: the surface stays on screen until the filtered frame is written
                commandBuffer.addCompletedHandler { _ in
                    Task { @MainActor in
                        self.surfaceContents[id] = nil
                    }
                }
            }
            // Core Image only writes the base level, so the blit rides the same command buffer
            // to stay ordered
            if hasMipmaps, let blit = commandBuffer.makeBlitCommandEncoder() {
                blit.generateMipmaps(for: texture)
                blit.endEncoding()
            }
            if unwrittenTextures[id] === texture {
                let written = ObjectIdentifier(texture)
                commandBuffer.addCompletedHandler { _ in
                    Task { @MainActor in
                        self.publishWrittenTexture(written, id: id)
                    }
                }
            }
            commandBuffer.commit()
        }
        (recorder as? any SurfaceFrameSource)?.setSurfaceOutput { [self] frame in
            guard fits(frame.contentSize) else { return }
            show(frame, id: id)
        }
    }

    func remove(id: Int32) {
        guard let recorder = recorders[id] else { return }
        recorder.stopRendering()
        recorders.removeValue(forKey: id)
        textures.removeValue(forKey: id)
        surfaceContents.removeValue(forKey: id)
        unwrittenTextures.removeValue(forKey: id)
        finishResize(id: id)
        resumeStaticTextureWaitersIfWritten()
    }

    func removeAll() {
        let ids = [Int32](recorders.keys)
        for id in ids {
            remove(id: id)
        }
    }

    public func pause() {
        for recorder in recorders.values {
            recorder.pauseRendering()
        }
    }

    public func resume() {
        for recorder in recorders.values {
            recorder.resumeRendering()
        }
    }
}
