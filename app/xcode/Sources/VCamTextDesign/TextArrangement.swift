import SIMDCompat

/// Where the laid-out lines go, and the sizes of the plate, the frame and the image. Coordinates are y-up
/// around the center of the text (of the plate when there is one). Each platform lays the glyphs out and
/// measures the line lengths and the typeface's vertical extent; the placement is the same everywhere, so
/// the same text gets the same shape and frame. Vertical text runs its lines (columns) right to left, each
/// from the top of its column downward.
public struct TextArrangement: Sendable {
    /// The start of each line's baseline. For vertical text, the top of the column; the line is drawn rotated down from there.
    public let origins: [TextPoint]
    /// The extent of the glyphs (without outlines)
    public let textRect: TextRect
    /// The extent of each line's glyphs, grown halfway into the gap to its neighbors (so the plates of the lines join).
    /// Empty lines are left out.
    public let lineRects: [TextRect]
    public let plate: TextPlateGeometry?
    /// The frame that is grabbed (the text or the plate, without the tail and shadows)
    public let content: TextRect
    /// The size of the image to draw. It holds the shadows, the outlines and the tail, centered on the origin.
    public let imageWidth: Double
    public let imageHeight: Double
    /// How far each outline reaches out from the glyph edge (including the emboldening and the outlines inside it).
    /// The first is the closest to the glyphs.
    public let outlineExtents: [Double]
    /// The shape the fill gradient is applied in; nil for a solid fill
    public let gradient: GradientGeometry?

    /// The shape that applies a gradient across the whole extent of the glyphs
    public enum GradientGeometry: Sendable {
        /// Straight from start to end, as long as the extent is from edge to edge
        case linear(Line)
        /// From the center to the corners of the extent
        case radial(Circle)

        public struct Line: Sendable {
            public let start: TextPoint
            public let end: TextPoint
        }

        public struct Circle: Sendable {
            public let center: TextPoint
            public let radius: Double
        }
    }

    /// - Parameters:
    ///   - lengths: The laid-out length of each line, split at the typed line breaks (pixels)
    ///   - ascent: The extent above the baseline. For vertical text, one side from the center of the laid-out column
    ///   - pictureWidth: The length of a plate that spans the picture (pixels); nil fits the plate to the text
    public init(
        lengths: [Double],
        ascent: Double,
        descent: Double,
        design: TextDesign,
        fontSize: Double,
        pictureWidth: Double?
    ) {
        let metrics = LineMetrics(lengths: lengths, ascent: ascent, descent: descent, design: design, fontSize: fontSize)
        origins = metrics.origins(design: design)
        let (along, across) = (metrics.length, metrics.thickness)
        let textRect =
            design.isVertical
            ? TextRect(left: -across / 2, top: -along / 2, width: across, height: along)
            : TextRect(left: -along / 2, top: -across / 2, width: along, height: across)
        self.textRect = textRect
        let lineRects = metrics.lineRects(origins: origins, isVertical: design.isVertical)
        self.lineRects = lineRects
        let plate = design.plate.map {
            TextPlateGeometry(
                plate: $0,
                text: TextPlateGeometry.Text(rect: textRect, lineRects: lineRects, isVertical: design.isVertical),
                fontSize: fontSize,
                pictureWidth: pictureWidth
            )
        }
        self.plate = plate
        let outline = design.outlineExtent * fontSize
        let content =
            plate?.body
            ?? (design.isVertical ? textRect.insetBy(dx: 0, dy: -outline) : textRect.insetBy(dx: -outline, dy: 0))
        self.content = content
        let ink =
            plate.map { $0.inkBounds.insetBy(dx: -$0.borderWidth, dy: -$0.borderWidth) }
            ?? textRect.insetBy(dx: -outline, dy: -outline)
        (imageWidth, imageHeight) = Self.imageSize(content: content, ink: ink, shadows: design.shadows, fontSize: fontSize)
        outlineExtents = Self.outlineExtents(of: design, fontSize: fontSize)
        gradient = Self.gradientGeometry(of: design.fill, in: textRect)
    }

    private static func outlineExtents(of design: TextDesign, fontSize: Double) -> [Double] {
        var extent = design.emboldening
        return design.outlines.map { outline in
            extent += outline.width
            return extent * fontSize
        }
    }

    private static func gradientGeometry(of fill: TextDesign.Fill, in rect: TextRect) -> GradientGeometry? {
        guard case .gradient(let gradient) = fill else { return nil }
        let center = TextPoint(rect.midX, rect.midY)
        switch gradient.kind {
        case .linear:
            // The angle is in screen orientation (down is positive), so flip the vertical in y-up coordinates
            let angle = gradient.angle * .pi / 180
            let direction = TextPoint(cos(angle), -sin(angle))
            let half = (abs(rect.width * direction.x) + abs(rect.height * direction.y)) / 2
            return .linear(.init(start: center - direction * half, end: center + direction * half))
        case .radial:
            let diagonal = (rect.width * rect.width + rect.height * rect.height).squareRoot()
            return .radial(.init(center: center, radius: diagonal / 2))
        }
    }

    /// The size that holds what is drawn (`ink`) and the shadows while keeping the center on the origin
    /// (both sides of each axis take the larger one)
    private static func imageSize(
        content: TextRect,
        ink: TextRect,
        shadows: [TextDesign.Shadow],
        fontSize: Double
    ) -> (width: Double, height: Double) {
        let shadowed = shadows.filter { $0.kind == .outer }
            .reduce(ink) { bounds, shadow in
                bounds.union(
                    ink.offsetBy(dx: shadow.offsetX * fontSize, dy: -shadow.offsetY * fontSize)
                        .insetBy(dx: -shadow.blur * fontSize * 2, dy: -shadow.blur * fontSize * 2)
                )
            }
        let halfWidth = max(abs(shadowed.minX), abs(shadowed.maxX), content.width / 2) + 1
        let halfHeight = max(abs(shadowed.minY), abs(shadowed.maxY), content.height / 2) + 1
        return ((halfWidth * 2).rounded(.up), (halfHeight * 2).rounded(.up))
    }
}

/// The measurements of how the lines stack
private struct LineMetrics {
    let lengths: [Double]
    let ascent: Double
    let descent: Double
    /// The thickness of a line (above and below the baseline)
    let lineBox: Double
    /// The distance between lines
    let pitch: Double
    /// The length of the longest line
    let length: Double
    /// The thickness of the stacked lines
    let thickness: Double

    init(lengths: [Double], ascent: Double, descent: Double, design: TextDesign, fontSize: Double) {
        self.lengths = lengths
        self.ascent = ascent
        self.descent = descent
        lineBox = ascent + descent
        // Thick outlines of neighboring lines would overlap into each other, so move the lines apart by the outlines
        pitch = lineBox * design.lineSpacing + design.outlineExtent * fontSize
        length = max(lengths.max() ?? 0, fontSize * 0.2)
        thickness = lineBox + pitch * Double(max(lengths.count - 1, 0))
    }

    /// The start of each line's baseline, placed by the alignment
    func origins(design: TextDesign) -> [TextPoint] {
        lengths.enumerated()
            .map { index, lineLength in
                let offset: Double =
                    switch design.alignment {
                    case .leading:
                        0
                    case .center:
                        (length - lineLength) / 2
                    case .trailing:
                        length - lineLength
                    }
                let across = thickness / 2 - pitch * Double(index)
                return design.isVertical
                    // From the right column leftward. The baseline sits at the center of the column (shifted for typefaces
                    // whose extents above and below differ).
                    ? TextPoint(across - lineBox / 2 - (ascent - descent) / 2, length / 2 - offset)
                    : TextPoint(-length / 2 + offset, across - ascent)
            }
    }

    /// The extent of each line's glyphs, grown up to the gap to its neighbors. Empty lines are left out.
    func lineRects(origins: [TextPoint], isVertical: Bool) -> [TextRect] {
        let gap = max(pitch - lineBox, 0) / 2
        return zip(origins, lengths)
            .filter { $0.1 > 0 }
            .map { origin, length in
                guard isVertical else {
                    let rect = TextRect(left: origin.x, top: origin.y - descent, width: length, height: lineBox)
                    return rect.insetBy(dx: 0, dy: -gap)
                }
                // A vertical line runs down from its top, and the column's center is off the baseline by half the
                // difference between the extents above and below
                let left = origin.x + (ascent - descent) / 2 - lineBox / 2
                return TextRect(left: left, top: origin.y - length, width: lineBox, height: length).insetBy(dx: -gap, dy: 0)
            }
    }
}

extension TextPlateGeometry {
    /// The rectangle around every part (including the tail)
    public var inkBounds: TextRect {
        parts.map(\.bounds).dropFirst().reduce(parts.first?.bounds ?? body) { $0.union($1) }
    }
}

extension TextPlateGeometry.Part {
    var bounds: TextRect {
        switch self {
        case .roundedRect(let rounded):
            return rounded.rect
        case .ellipse(let rect):
            return rect
        case .polygon(let points):
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            let (left, top) = (xs.min() ?? 0, ys.min() ?? 0)
            return TextRect(left: left, top: top, width: (xs.max() ?? 0) - left, height: (ys.max() ?? 0) - top)
        }
    }
}
