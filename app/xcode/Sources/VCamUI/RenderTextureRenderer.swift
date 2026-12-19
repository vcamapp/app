import Foundation
import CoreImage
import AppKit
import VCamEntity

@MainActor
public protocol RenderTextureRenderer: AnyObject {
    var size: CGSize { get }
    /// The texture's own pixel size, for a source that is deliberately kept at a different
    /// resolution than the size it is drawn at (a supersampled text)
    var textureSize: CGSize { get }
    var cropRect: CGRect { get }
    var filter: ImageFilter? { get set }
    /// Whether the content only changes when the user edits it. A static source is worth
    /// mipmapping, because the preview shrinks it to the window and thin drawings such as an
    /// outlined text alias away without it.
    var isStaticSource: Bool { get }

    func setRenderTexture(updator: @escaping (CIImage) -> Void)
    func snapshot() async -> CIImage
    func updateTextureSizeIfNeeded(imageWidth: CGFloat, imageHeight: CGFloat) -> Bool

    func disableRenderTexture()

    /// Told when the object is hidden or shown, so that a source can skip the work nobody sees
    func setObjectHidden(_ isHidden: Bool)
    /// Told when the composited output loses or regains everyone who sees it, see `RenderTextureManager.isOutputWatched`
    func setOutputWatched(_ isWatched: Bool)

    func pauseRendering()
    func resumeRendering()
    func stopRendering()
}

/// A frame that already sits in a surface the GPU can read, with the part of it to show
public struct SurfaceFrame {
    public var pixelBuffer: CVPixelBuffer
    /// In pixels of the surface, from its top-left
    public var region: CGRect
    /// The pixel size of the source's whole content, of which `region` is the cropped part
    public var contentSize: CGSize
    /// Whatever keeps the source from writing its next frame into the surface
    public var owner: AnyObject

    public init(pixelBuffer: CVPixelBuffer, region: CGRect, contentSize: CGSize, owner: AnyObject) {
        self.pixelBuffer = pixelBuffer
        self.region = region
        self.contentSize = contentSize
        self.owner = owner
    }
}

/// A stream whose frames need no drawing to be shown, unless a filter changes their pixels
@MainActor
public protocol SurfaceFrameSource: RenderTextureRenderer {
    /// A frame that needs no drawing goes to `output` as it is, instead of to the updator of
    /// `setRenderTexture` as an image to draw
    func setSurfaceOutput(_ output: @escaping (SurfaceFrame) -> Void)
}

/// A source that can come at the resolution it is drawn at, so that a large one shown small costs little
@MainActor
protocol OutputFittedRenderer: RenderTextureRenderer {
    /// The pixels the shown part spans in the output, beyond which more resolution only adds cost
    var outputPixelWidth: CGFloat? { get set }
}

public extension RenderTextureRenderer {
    var textureSize: CGSize { size }

    var isStaticSource: Bool { false }

    func updateTextureSizeIfNeeded(imageWidth: CGFloat, imageHeight: CGFloat) -> Bool {
        false
    }

    func setObjectHidden(_ isHidden: Bool) {}

    func setOutputWatched(_ isWatched: Bool) {}

    func filtered(_ image: CIImage) -> CIImage {
        filter?.apply(to: image) ?? image
    }

    func croppedSnapshot() async -> NSImage {
        let image = await snapshot()
        return cropped(of: image).nsImage()
    }

    func cropped(of image: CIImage) -> CIImage {
        var cropRect = cropRect.applying(.init(scaleX: image.extent.width, y: image.extent.height))
        cropRect.origin.y = image.extent.height - cropRect.height - cropRect.origin.y // Convert to bottom-left-origin coordinate system
        return image.cropped(to: cropRect)
    }
}

@MainActor
public class StaticImageRenderer: RenderTextureRenderer {
    private var image: CIImage
    private var render: (CIImage) -> Void = { _ in }

    public init(image: CIImage, filter: ImageFilter? = nil) {
        self.image = image
        self.filter = filter
    }

    public var size: CGSize { image.extent.size }
    public var cropRect: CGRect { .unit }
    public var isStaticSource: Bool { true }

    public var filter: ImageFilter? {
        didSet { render(outputImage) }
    }

    public func setRenderTexture(updator: @escaping (CIImage) -> Void) {
        render = updator
        updator(outputImage)
    }

    public func snapshot() -> CIImage {
        image
    }

    public func disableRenderTexture() {
        render = { _ in }
    }

    public func pauseRendering() {}
    public func resumeRendering() {}

    public func stopRendering() {
        disableRenderTexture()
    }

    func setImage(_ image: CIImage) {
        self.image = image
        render(outputImage)
    }

    private var outputImage: CIImage {
        filtered(image)
    }
}
