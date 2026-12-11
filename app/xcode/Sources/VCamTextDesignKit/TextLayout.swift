import CoreGraphics
import CoreText
import Foundation
import VCamTextDesign

/// One text laid out at `fontSize` (pixels). Coordinates are y-up (the Core Graphics orientation) around the
/// center of the text (of the plate when there is one), and the image (`imageSize`) is drawn so that its
/// center is that origin. Lines break where a break was typed, and at `Wrap.length` when a wrap is given
/// (without one, wrapping on its own would change the shape of text that keeps its placed size).
/// Vertical text runs its lines (columns) right to left; each
/// line is laid out with vertical glyph forms and drawn rotated by 90° (Han characters and kana stay
/// upright, Latin letters lie on their side).
public struct TextLayout {
    public let fontSize: CGFloat
    /// The frame that is grabbed (the text or the plate, without the tail and shadows)
    public let contentSize: CGSize
    /// The size of the drawn image. It holds the shadows, the outlines and the tail, and shares its center with `contentSize`.
    public let imageSize: CGSize
    /// The extent of the glyphs (without outlines), centered on the origin when there is no plate
    public var textSize: CGSize { textRect.size }
    /// The edge the lines are laid against
    public var alignment: TextDesign.Alignment { design.alignment }
    /// The number of lines laid out (typed and wrapped)
    public var lineCount: Int { lines.count }
    private let design: TextDesign
    private let lines: [Line]
    private let textRect: CGRect
    private let platePath: CGPath?
    /// How far each outline reaches out from the glyph edge (`TextArrangement.outlineExtents`)
    private let outlineExtents: [Double]
    private let gradient: (stops: [TextDesign.Gradient.Stop], geometry: TextArrangement.GradientGeometry)?

    /// Breaks lines that grow past a length, the way a paragraph wraps
    public struct Wrap: Sendable {
        /// The longest a line gets (pixels; for vertical text, the length of a column)
        public var length: CGFloat
        /// Stretches every wrapped line to the longest line (the last line of a paragraph keeps its length)
        public var justifies: Bool

        public init(length: CGFloat, justifies: Bool = false) {
            self.length = length
            self.justifies = justifies
        }
    }

    private struct Line {
        /// The line that takes its color from the context (outlines and the gradient's cutout)
        let shape: CTLine
        /// The line that carries a color per glyph (the fill; with a gradient, only the individually colored text)
        let paint: CTLine
        /// The start of the baseline. For vertical text, the top of the column; the line is drawn rotated down from there.
        let origin: CGPoint
        /// The underline and the strikethrough, relative to `origin`
        let decorations: [CGRect]
    }

    private struct LineMetrics {
        let lengths: [CGFloat]
        let ascent: CGFloat
        let descent: CGFloat
    }

    /// Whitespace alone isn't laid out.
    /// - Parameters:
    ///   - pictureWidth: The length of a plate that spans the picture (pixels); nil fits the plate to the text
    ///   - typeface: Draws with this typeface as it is, instead of the one the design picks for the text
    ///     (the glyph width and the fallbacks of the design aren't applied)
    public init?(
        text: TextContent,
        design: TextDesign,
        fontSize: CGFloat,
        pictureWidth: CGFloat? = nil,
        typeface: CTFont? = nil,
        wrap: Wrap? = nil
    ) {
        guard !text.isBlank, fontSize > 0 else { return nil }
        self.design = design
        self.fontSize = fontSize
        let string = design.textCase.apply(to: text.string)
        let font = typeface ?? TextTypeface.font(for: design, string: string, size: fontSize)
        let pieces = TextLineBuilder.lines(of: text, cased: string, design: design, font: font, wrap: wrap)
        let metrics = Self.measure(pieces, font: font, isVertical: design.isVertical)
        let arrangement = TextArrangement(
            lengths: metrics.lengths.map(Double.init),
            ascent: metrics.ascent,
            descent: metrics.descent,
            design: design,
            fontSize: fontSize,
            pictureWidth: pictureWidth.map(Double.init)
        )
        let longest = metrics.lengths.max() ?? 0
        lines = zip(zip(pieces, metrics.lengths), arrangement.origins)
            .map { measured, origin in
                let (piece, length) = measured
                let justified = wrap?.justifies == true && piece.endsAtWrap
                return Line(
                    shape: justified ? Self.justified(piece.shape, to: longest) : piece.shape,
                    paint: justified ? Self.justified(piece.paint, to: longest) : piece.paint,
                    origin: CGPoint(x: origin.x, y: origin.y),
                    decorations: Self.decorations(of: design, font: font, length: justified ? longest : length)
                )
            }
        textRect = arrangement.textRect.cgRect
        platePath = arrangement.plate.map { TextPlateShape($0).path }
        contentSize = arrangement.content.cgRect.size
        imageSize = CGSize(width: arrangement.imageWidth, height: arrangement.imageHeight)
        outlineExtents = arrangement.outlineExtents
        gradient =
            if case .gradient(let gradient) = design.fill, let geometry = arrangement.gradient {
                (gradient.sortedStops, geometry)
            } else {
                nil
            }
    }

    /// The length of each line and the thickness of a line (above and below the baseline). A vertical line spreads
    /// to both sides of its central baseline, so the thickness comes from the laid-out lines instead of the typeface.
    private static func measure(
        _ pieces: [TextLineBuilder.Piece],
        font: CTFont,
        isVertical: Bool
    ) -> LineMetrics {
        var lineAscent: CGFloat = 0
        var lineDescent: CGFloat = 0
        let lengths = pieces.map { piece in
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let length = CGFloat(CTLineGetTypographicBounds(piece.paint, &ascent, &descent, nil))
            lineAscent = max(lineAscent, ascent)
            lineDescent = max(lineDescent, descent)
            // The space a line wraps at hangs past its end
            return piece.endsAtWrap ? length - CGFloat(CTLineGetTrailingWhitespaceWidth(piece.paint)) : length
        }
        guard isVertical, lineAscent + lineDescent > 0 else {
            return LineMetrics(lengths: lengths, ascent: CTFontGetAscent(font), descent: CTFontGetDescent(font))
        }
        return LineMetrics(lengths: lengths, ascent: lineAscent, descent: lineDescent)
    }

    private static func justified(_ line: CTLine, to length: CGFloat) -> CTLine {
        CTLineCreateJustifiedLine(line, 1, Double(length)) ?? line
    }

    /// Vertical text gets none: its baseline runs through the center of the glyphs
    private static func decorations(of design: TextDesign, font: CTFont, length: CGFloat) -> [CGRect] {
        guard !design.isVertical, length > 0 else { return [] }
        let thickness = CTFontGetUnderlineThickness(font)
        var rects: [CGRect] = []
        if design.isUnderlined {
            rects.append(CGRect(x: 0, y: CTFontGetUnderlinePosition(font) - thickness / 2, width: length, height: thickness))
        }
        if design.hasStrikethrough {
            rects.append(CGRect(x: 0, y: (CTFontGetXHeight(font) - thickness) / 2, width: length, height: thickness))
        }
        return rects
    }

    /// The image drawn at `scale` times the pixels
    public func makeImage(scale: CGFloat = 1) -> CGImage? {
        let width = Int((imageSize.width * scale).rounded(.up))
        let height = Int((imageSize.height * scale).rounded(.up))
        guard let context = TextBitmap.makeContext(width: width, height: height) else { return nil }
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.scaleBy(x: scale, y: scale)
        draw(in: context)
        return context.makeImage()
    }

    /// Draws centered on the origin (a y-up context). Every outer shadow is cast from the plate, outlines and fill
    /// together (cast per part, the text's shadow would land on the plate), with the first shadow in front.
    public func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity
        context.setLineJoin(.round)
        let outerShadows = design.shadows.filter { $0.kind == .outer }
        guard !outerShadows.isEmpty else {
            drawBody(in: context)
            return
        }
        for shadow in outerShadows.reversed() {
            context.saveGState()
            setShadow(shadow, in: context)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            drawBody(in: context)
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    /// A shadow's offset and blur ignore the context's transform (they apply in output pixels), so rotate and scale
    /// them by the current transform first. Otherwise the shadow shrinks in an image drawn enlarged, and doesn't
    /// turn with text placed at an angle.
    private func setShadow(_ shadow: TextDesign.Shadow, in context: CGContext) {
        let transform = context.ctm
        let offset = CGSize(width: shadow.offsetX * fontSize, height: -shadow.offsetY * fontSize)
        let scale = Self.scale(of: transform)
        context.setShadow(
            offset: CGSize(
                width: offset.width * transform.a + offset.height * transform.c,
                height: offset.width * transform.b + offset.height * transform.d
            ),
            blur: shadow.blur * fontSize * scale,
            color: shadow.color.cgColor
        )
    }

    private func drawBody(in context: CGContext) {
        drawPlate(in: context)
        drawOutlines(in: context)
        drawFill(in: context)
        drawInnerShadows(in: context)
    }

    private func drawPlate(in context: CGContext) {
        guard let platePath, let plate = design.plate else { return }
        context.addPath(platePath)
        context.setFillColor(plate.color.cgColor)
        context.fillPath()
        if let border = plate.border {
            context.addPath(platePath)
            context.setStrokeColor(border.cgColor)
            context.setLineWidth(TextPlateGeometry.borderWidth(fontSize: fontSize))
            context.strokePath()
        }
    }

    /// Drawn from the outer outline in (a stroke grows to both sides of the glyph edge, so it is twice as wide as the reach)
    private func drawOutlines(in context: CGContext) {
        context.setTextDrawingMode(.stroke)
        for (outline, extent) in zip(design.outlines, outlineExtents).reversed() {
            context.setStrokeColor(outline.color.cgColor)
            context.setLineWidth(extent * 2)
            draw(\.shape, decorations: .stroke, in: context)
        }
    }

    /// The line attributes carry the fill colors (those of individually colored text too). A gradient is cut out by
    /// the glyph shape first, and only the individually colored text is drawn on top.
    private func drawFill(in context: CGContext) {
        if let gradient {
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            drawGlyphMask(in: context)
            context.setBlendMode(.sourceIn)
            TextGradientPainter(stops: gradient.stops, geometry: gradient.geometry).paint(in: context)
            context.endTransparencyLayer()
        }
        context.setTextDrawingMode(.fill)
        guard case .solid(let color) = design.fill else {
            draw(\.paint, decorations: nil, in: context)
            return
        }
        context.setFillColor(color.cgColor)
        draw(\.paint, decorations: .fill, in: context)
    }

    /// Casts shadows on the inside edge of the glyphs: clip to the glyph shape, then cast the shadow of a shape
    /// that fills everything outside the glyphs (only what falls inside them remains). The clip is a mask of the
    /// glyph shape (erasing by the glyph shape only affects the glyphs' own extent and leaves the outside fill).
    private func drawInnerShadows(in context: CGContext) {
        let shadows = design.shadows.filter { $0.kind == .inner }
        guard !shadows.isEmpty, let mask = glyphMask(for: context) else { return }
        // The shape outside the glyphs has to reach further than the offset and blur, or the edge shadow gets cut
        let reach = shadows.map { abs($0.offsetX) + abs($0.offsetY) + $0.blur * 3 }.max() ?? 0
        let margin = (reach + design.outlineExtent + 1) * fontSize
        let bounds = textRect.insetBy(dx: -margin, dy: -margin)
        let toDevice = context.userSpaceToDeviceSpaceTransform
        for shadow in shadows.reversed() {
            context.saveGState()
            // The mask is made of the context's own pixels, so it is laid over them one to one
            context.concatenate(toDevice.inverted())
            context.clip(to: mask.rect, mask: mask.image)
            context.concatenate(toDevice)
            setShadow(shadow, in: context)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setFillColor(TextColor.black.cgColor)
            context.fill(bounds)
            context.setBlendMode(.destinationOut)
            drawGlyphMask(in: context)
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    /// A gray mask with the glyph shape in white, and the rectangle of `context`'s pixels it covers. A mask
    /// that doesn't sit on the pixels is resampled when it clips, which lets the shape outside the glyphs
    /// show through along their edge.
    private func glyphMask(for context: CGContext) -> (image: CGImage, rect: CGRect)? {
        // Glyphs can stick out of the laid-out extent a little (italics, the emboldening)
        let padding = (design.emboldening + 0.3) * fontSize
        let toDevice = context.userSpaceToDeviceSpaceTransform
        let rect = textRect.insetBy(dx: -padding, dy: -padding).applying(toDevice).integral
        guard rect.width > 0, rect.height > 0,
            let mask = CGContext(
                data: nil,
                width: Int(rect.width),
                height: Int(rect.height),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else { return nil }
        mask.translateBy(x: -rect.minX, y: -rect.minY)
        mask.concatenate(toDevice)
        mask.textMatrix = .identity
        mask.setLineJoin(.round)
        drawGlyphMask(in: mask, color: CGColor(gray: 1, alpha: 1))
        return mask.makeImage().map { ($0, rect) }
    }

    /// Fills the glyph shape (with the emboldening) opaquely: the cutout for the gradient and the inner shadows
    private func drawGlyphMask(in context: CGContext, color: CGColor = TextColor.black.cgColor) {
        context.setFillColor(color)
        context.setStrokeColor(color)
        context.setLineWidth(design.emboldening * fontSize * 2)
        context.setTextDrawingMode(design.emboldening > 0 ? .fillStroke : .fill)
        draw(\.shape, decorations: .fill, in: context)
    }

    /// The scale of the transform (without the rotation)
    private static func scale(of transform: CGAffineTransform) -> CGFloat {
        abs(transform.a * transform.d - transform.b * transform.c).squareRoot()
    }

    /// - Parameter mode: How the underline and the strikethrough are drawn, in the context's colors; nil leaves them out
    private func draw(_ kind: KeyPath<Line, CTLine>, decorations mode: CGPathDrawingMode?, in context: CGContext) {
        for line in lines {
            guard design.isVertical else {
                context.textPosition = line.origin
                CTLineDraw(line[keyPath: kind], context)
                if let mode, !line.decorations.isEmpty {
                    context.addRects(line.decorations.map { $0.offsetBy(dx: line.origin.x, dy: line.origin.y) })
                    context.drawPath(using: mode)
                }
                continue
            }
            context.saveGState()
            context.translateBy(x: line.origin.x, y: line.origin.y)
            context.rotate(by: -.pi / 2)
            context.textPosition = .zero
            CTLineDraw(line[keyPath: kind], context)
            context.restoreGState()
        }
    }
}

/// Lays the typed text out line by line: the lines for the outlines and the gradient's cutout (colored from the
/// context) and the lines filled with per-glyph colors cover the same ranges.
private enum TextLineBuilder {
    struct Piece {
        let shape: CTLine
        let paint: CTLine
        /// Whether the line ends where it was wrapped instead of at a typed break or the end of the text
        let endsAtWrap: Bool
    }

    /// The lines split at the typed line breaks, and where `wrap` breaks them. An empty line after a trailing
    /// break counts as a line, as typed.
    /// - Parameter string: `text` with its case changed the way the design asks
    static func lines(
        of text: TextContent,
        cased string: String,
        design: TextDesign,
        font: CTFont,
        wrap: TextLayout.Wrap?
    ) -> [Piece] {
        var base: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font]
        // A kern of 0 isn't the same as none: it turns the typeface's own kerning off
        if design.tracking != 0 {
            base[.init(kCTKernAttributeName as String)] = design.tracking * CTFontGetSize(font)
        }
        if design.isVertical {
            base[.init(kCTVerticalFormsAttributeName as String)] = true
        }
        let shape = NSMutableAttributedString(string: string, attributes: base)
        let whole = NSRange(location: 0, length: shape.length)
        shape.addAttribute(.init(kCTForegroundColorFromContextAttributeName as String), value: true, range: whole)
        let paint = NSMutableAttributedString(string: string, attributes: base)
        let unpainted: TextColor? =
            switch design.fill {
            case .solid(let color):
                color
            case .gradient:
                nil
            }
        paint.addAttributes(paintAttributes(unpainted, design: design), range: whole)
        for run in text.colorRuns {
            let range = NSIntersectionRange(run.range, whole)
            guard range.length > 0 else { continue }
            paint.addAttributes(paintAttributes(run.color, design: design), range: range)
        }
        var ranges: [NSRange] = []
        (string as NSString)
            .enumerateSubstrings(in: whole, options: [.byLines, .substringNotRequired]) { _, range, _, _ in
                ranges.append(range)
            }
        if string.hasSuffix("\n") {
            ranges.append(NSRange(location: whole.length, length: 0))
        }
        return ranges.flatMap { typed in
            let wrapped = wrap.map { Self.wrapped(typed, of: paint, at: $0.length) } ?? [typed]
            return wrapped.map { range in
                Piece(
                    shape: CTLineCreateWithAttributedString(shape.attributedSubstring(from: range)),
                    paint: CTLineCreateWithAttributedString(paint.attributedSubstring(from: range)),
                    endsAtWrap: NSMaxRange(range) < NSMaxRange(typed)
                )
            }
        }
    }

    /// The ranges `line` (a typed line of `string`) is broken into so that no line is longer than `length`
    private static func wrapped(_ line: NSRange, of string: NSAttributedString, at length: CGFloat) -> [NSRange] {
        guard line.length > 0, length > 0 else { return [line] }
        let typesetter = CTTypesetterCreateWithAttributedString(string.attributedSubstring(from: line))
        var ranges: [NSRange] = []
        var start = 0
        while start < line.length {
            // A glyph wider than the length still takes a line of its own
            let count = max(CTTypesetterSuggestLineBreak(typesetter, start, Double(length)), 1)
            ranges.append(NSRange(location: line.location + start, length: count))
            start += count
        }
        return ranges
    }

    /// The fill color. nil draws nothing (when only the individually colored text goes on top of a gradient). A thin
    /// typeface is emboldened by a stroke in the fill color (the stroke width is a percentage of the font size,
    /// and a negative value draws both the fill and the stroke).
    private static func paintAttributes(_ color: TextColor?, design: TextDesign) -> [NSAttributedString.Key: Any] {
        let color = color?.cgColor ?? CGColor(gray: 0, alpha: 0)
        var attributes: [NSAttributedString.Key: Any] = [.init(kCTForegroundColorAttributeName as String): color]
        if design.emboldening > 0 {
            attributes[.init(kCTStrokeWidthAttributeName as String)] = -design.emboldening * 2 * 100
            attributes[.init(kCTStrokeColorAttributeName as String)] = color
        }
        return attributes
    }
}

/// Fills the whole extent of the glyphs with the gradient
private struct TextGradientPainter {
    let stops: [TextDesign.Gradient.Stop]
    let geometry: TextArrangement.GradientGeometry

    func paint(in context: CGContext) {
        guard
            let shading = CGGradient(
                colorsSpace: TextBitmap.colorSpace,
                colors: stops.map(\.color.cgColor) as CFArray,
                locations: stops.map { CGFloat($0.location) }
            )
        else { return }
        let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch geometry {
        case .linear(let line):
            context.drawLinearGradient(
                shading,
                start: CGPoint(x: line.start.x, y: line.start.y),
                end: CGPoint(x: line.end.x, y: line.end.y),
                options: options
            )
        case .radial(let circle):
            let center = CGPoint(x: circle.center.x, y: circle.center.y)
            context.drawRadialGradient(
                shading,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: circle.radius,
                options: options
            )
        }
    }
}
