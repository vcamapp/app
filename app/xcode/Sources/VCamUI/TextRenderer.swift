import Foundation
import CoreImage
import CoreText
import AppKit
import VCamEntity
import VCamBridge
import VCamTextDesignKit

public final class TextRenderer: StaticImageRenderer {
    /// Changing these together rasterizes only once
    public struct Layout: Equatable, Sendable {
        public init(configuration: TextObjectConfiguration, displayScale: Double = 1, renderScale: Double = MainTexture.shared.renderScale) {
            self.configuration = configuration
            self.displayScale = displayScale
            self.renderScale = renderScale
        }

        public var configuration: TextObjectConfiguration
        /// Canvas pixels per layout point. The text is rasterized at the size it is
        /// displayed at, so the compositor samples the texture 1:1; minifying a bitmap
        /// authored at the configuration's own font size destroys thin outlines.
        public var displayScale: Double
        /// Output pixels per canvas pixel. The texture is only read by the composition at the
        /// output resolution, so anything above it is wasted and anything below it is lost detail.
        public var renderScale: Double
    }

    public init(layout: Layout) {
        self.layout = layout
        super.init(image: Self.renderImage(layout.rasterConfiguration))
    }

    public var layout: Layout {
        didSet {
            guard layout != oldValue else { return }
            setImage(Self.renderImage(layout.rasterConfiguration))
        }
    }

    /// Compares in pixels because geometry round-trips through 32-bit floats and whole-pixel
    /// regions, so the scale that comes back never equals the one set; comparing scales would
    /// rasterize on every click.
    public func setScale(display displayScale: Double, render renderScale: Double) {
        guard Layout.isUsableScale(displayScale), Layout.isUsableScale(renderScale) else { return }
        guard abs(layoutSize.width * displayScale * renderScale - textureSize.width) >= 1 else { return }
        layout = .init(configuration: layout.configuration, displayScale: displayScale, renderScale: renderScale)
    }

    /// The size the text is displayed at, in canvas pixels
    public override var size: CGSize {
        textureSize * (1 / layout.normalizedRenderScale)
    }

    /// The texture's own pixel size, which is what the composition has to allocate
    public var textureSize: CGSize {
        super.size
    }

    /// The size the text occupies at its own font size, which is independent of how large
    /// the object is drawn; placement math works in this space so it survives a rescale.
    public var layoutSize: CGSize {
        size * (1 / layout.normalizedDisplayScale)
    }

}

private extension TextRenderer.Layout {
    /// A scale that can't be used as a multiplier falls back to 1 instead of collapsing the bitmap
    static func isUsableScale(_ scale: Double) -> Bool {
        scale.isFinite && scale > 0
    }

    var normalizedDisplayScale: Double {
        Self.isUsableScale(displayScale) ? displayScale : 1
    }

    var normalizedRenderScale: Double {
        Self.isUsableScale(renderScale) ? renderScale : 1
    }

    var rasterConfiguration: TextObjectConfiguration {
        var configuration = configuration
        configuration.fontSize = TextObjectConfiguration.normalizedFontSize(configuration.fontSize)
        return configuration.scaled(by: normalizedDisplayScale * normalizedRenderScale)
    }
}

extension TextRenderer {
    /// A laid-out text, before any pixels exist. Measuring costs the Core Text layout but
    /// not the rasterization, which is what makes fitting an object to its text affordable.
    private struct Rendering {
        /// nil when there is nothing to draw (whitespace alone)
        let layout: TextLayout?
        /// The room the text takes, which is taller than the glyphs when the line height isn't 1
        let textSize: CGSize
        /// Where the center of `layout` goes, from the bottom left of the room
        let layoutCenter: CGPoint
        let padding: Double

        /// The bitmap the drawing needs, including room for the decorations around the glyphs
        var size: CGSize {
            .init(width: ceil(textSize.width) + padding * 2, height: ceil(textSize.height) + padding * 2)
        }

        var drawRect: CGRect {
            .init(x: padding, y: padding, width: ceil(textSize.width), height: ceil(textSize.height))
        }
    }

    static func measure(_ configuration: TextObjectConfiguration) -> CGSize {
        makeRendering(configuration).size
    }

    private static func makeRendering(_ configuration: TextObjectConfiguration) -> Rendering {
        // The face can be missing when a scene made on another machine used a third-party font
        let font = (NSFont(name: configuration.fontName, size: configuration.fontSize)
            ?? .systemFont(ofSize: configuration.fontSize)) as CTFont
        let lines = TextObjectLines(configuration: configuration, font: font)
        let layout = lines.layout()
        let textSize = layout.map(lines.roomSize) ?? configuration.blankSize(font: font)

        // Pad the bitmap so that decorations drawn outside the glyph bounds aren't clipped.
        // Inner shadows stay within the glyphs; blurs spread the whole image afterwards.
        let outlineWidth = configuration.outlines.map(\.width).max() ?? 0
        let shadowMargin = configuration.dropShadows.map { max(abs($0.x), abs($0.y)) + $0.blur }.max() ?? 0
        let blurMargin = (configuration.blurs.map(\.radius).max() ?? 0) * 3
        return .init(
            layout: layout,
            textSize: textSize,
            layoutCenter: layout.map(lines.center) ?? .zero,
            padding: max(ceil(outlineWidth + shadowMargin), ceil(configuration.background?.padding ?? 0)) + ceil(blurMargin)
        )
    }

    static func renderImage(_ configuration: TextObjectConfiguration) -> CIImage {
        let rendering = makeRendering(configuration)
        let size = rendering.size
        guard let context = TextBitmap.makeContext(width: Int(size.width), height: Int(size.height)) else { return .empty() }

        let drawRect = rendering.drawRect

        // The background stays behind the shadows of the text, which fall onto it
        if let background = configuration.background {
            let rect = drawRect.insetBy(dx: -background.padding, dy: -background.padding)
            let radius = min(background.cornerRadius, min(rect.width, rect.height) / 2)
            context.setFillColor(background.color.nsColor.cgColor)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }

        if let layout = rendering.layout {
            context.translateBy(x: drawRect.minX + rendering.layoutCenter.x, y: drawRect.minY + rendering.layoutCenter.y)
            layout.draw(in: context)
        }

        guard let cgImage = context.makeImage() else { return .empty() }
        var result = CIImage(cgImage: cgImage)
        for blur in configuration.blurs.reversed() {
            result = result.clampedToExtent().applyingGaussianBlur(sigma: blur.radius).cropped(to: result.extent)
        }
        return result
    }
}
