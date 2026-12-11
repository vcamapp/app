import SIMDCompat

/// The outline of the shape laid behind text (`TextDesign.Plate`), y-up around the center of the text.
/// The outline is one shape made of overlapping `parts`; each platform's drawing joins the parts and fills them.
public struct TextPlateGeometry: Sendable {
    /// A rectangle with rounded corners
    public struct RoundedRect: Sendable {
        public let rect: TextRect
        public let radius: Double
    }

    public enum Part: Sendable {
        case roundedRect(RoundedRect)
        case ellipse(TextRect)
        /// A polygon through the vertices in order
        case polygon([TextPoint])
    }

    /// The rectangle around the shape without its tail (the frame that is grabbed)
    public let body: TextRect
    /// The parts that overlap into one shape
    public let parts: [Part]
    /// The width of the border line; 0 without a border
    public let borderWidth: Double

    /// The number of spikes
    private static let spikes = 14

    /// The extent of the text the plate is laid behind
    public struct Text: Sendable {
        /// The extent of the glyphs
        public let rect: TextRect
        /// The extent of each line (touching the next line)
        public let lineRects: [TextRect]
        /// Vertical text. The plate's padding is wider along the direction the lines run.
        public let isVertical: Bool

        public init(rect: TextRect, lineRects: [TextRect], isVertical: Bool) {
            self.rect = rect
            self.lineRects = lineRects
            self.isVertical = isVertical
        }
    }

    /// - Parameter pictureWidth: The length of a plate that spans the picture (pixels); nil fits the plate to the text
    public init(plate: TextDesign.Plate, text: Text, fontSize: Double, pictureWidth: Double?) {
        borderWidth = plate.border == nil ? 0 : Self.borderWidth(fontSize: fontSize)
        switch plate.kind {
        case .band:
            body = Self.band(plate: plate, text: text, fontSize: fontSize, pictureWidth: pictureWidth)
            parts = [Self.roundedRect(body, cornerRadius: plate.cornerRadius)]
            return
        case .lines:
            // The plates of the lines overlap into one shape (a gap between lines reads as separate labels)
            let rects = text.lineRects.map {
                Self.bandRect(around: $0, plate: plate, fontSize: fontSize, isVertical: text.isVertical)
            }
            let shapes = rects.isEmpty ? [text.rect] : rects
            parts = shapes.map { Self.roundedRect($0, cornerRadius: plate.cornerRadius) }
            body = shapes.dropFirst().reduce(shapes[0]) { $0.union($1) }
            return
        case .balloon, .burst:
            let radii = Self.ellipseRadii(around: text.rect, padding: fontSize * plate.padding)
            body = TextRect(left: -radii.x, top: -radii.y, width: radii.x * 2, height: radii.y * 2)
            let shape = plate.kind == .burst ? Self.burst(radii: radii) : .ellipse(body)
            parts = [shape] + Self.tailParts(plate.tail, body: body, fontSize: fontSize)
        }
    }

    public static func borderWidth(fontSize: Double) -> Double {
        fontSize * 0.06
    }

    private static func band(
        plate: TextDesign.Plate,
        text: Text,
        fontSize: Double,
        pictureWidth: Double?
    ) -> TextRect {
        let rect = bandRect(around: text.rect, plate: plate, fontSize: fontSize, isVertical: text.isVertical)
        guard plate.spansPicture, let pictureWidth else { return rect }
        let width = max(pictureWidth, rect.width)
        return TextRect(left: -width / 2, top: rect.minY, width: width, height: rect.height)
    }

    /// Text looks cramped unless there is more room along the line than between glyphs, so the padding
    /// is split into 1.5 times and 0.75 times
    private static func bandRect(
        around rect: TextRect,
        plate: TextDesign.Plate,
        fontSize: Double,
        isVertical: Bool
    ) -> TextRect {
        let along = fontSize * plate.padding * 1.5
        let across = fontSize * plate.padding * 0.75
        return isVertical ? rect.insetBy(dx: -across, dy: -along) : rect.insetBy(dx: -along, dy: -across)
    }

    private static func roundedRect(_ rect: TextRect, cornerRadius: Double) -> Part {
        .roundedRect(RoundedRect(rect: rect, radius: min(rect.width, rect.height) / 2 * min(max(cornerRadius, 0), 1)))
    }

    /// The radii that put the corners of the padded text rectangle on the ellipse. Growing both axes by the
    /// same factor (√2) leaves too much room beside wide text, so the short side grows more and the long
    /// side less (any such pair keeps the corners on the ellipse).
    static func ellipseRadii(around textRect: TextRect, padding: Double) -> TextPoint {
        let half = TextPoint(textRect.width / 2 + padding, textRect.height / 2 + padding)
        let long = max(half.x, half.y)
        let short = max(min(half.x, half.y), 1)
        // √2 for a square, 1.75 for an aspect ratio of 3 and beyond
        let shortScale = 2.squareRoot() + (1.75 - 2.squareRoot()) * min(1, (long / short - 1) / 2)
        let longScale = 1 / (1 - 1 / (shortScale * shortScale)).squareRoot()
        return half.x >= half.y
            ? TextPoint(half.x * longScale, half.y * shortScale)
            : TextPoint(half.x * shortScale, half.y * longScale)
    }

    /// Points alternating around the ellipse, every other one pushed outward into a spike
    private static func burst(radii: TextPoint) -> Part {
        .polygon(
            (0..<(spikes * 2))
                .map { index in
                    let angle = Double(index) * .pi / Double(spikes)
                    let reach = index.isMultiple(of: 2) ? 1.3 : 1
                    return TextPoint(cos(angle) * radii.x * reach, sin(angle) * radii.y * reach)
                }
        )
    }

    private static func tailParts(_ tail: BalloonTail?, body: TextRect, fontSize: Double) -> [Part] {
        guard let tail else { return [] }
        return [self.tail(tail, radii: TextPoint(body.width / 2, body.height / 2), fontSize: fontSize)]
    }

    /// A triangle reaching out from the ellipse. Its base starts inside the edge so it joins the ellipse seamlessly.
    private static func tail(_ tail: BalloonTail, radii: TextPoint, fontSize: Double) -> Part {
        // The tail's direction is y-down, so flip it here
        let direction = TextPoint(tail.direction.x, -tail.direction.y)
        // A diagonal tail leaves from about halfway in, pointing down (or up), instead of from near the side
        // (hitting the edge along its own direction makes it trail off sideways on a wide ellipse)
        let lean = 0.6
        let angle = atan2(direction.y, direction.x * lean)
        let edge = TextPoint(cos(angle) * radii.x, sin(angle) * radii.y)
        let outward = TextPoint(direction.x * lean, direction.y)
        let along = outward / (outward * outward).sum().squareRoot()
        let normal = TextPoint(-along.y, along.x)
        let length = fontSize * 0.9
        let halfBase = fontSize * 0.28
        let root = edge - along * fontSize * 0.35
        // Leaning the tip a little to one side bends it toward the speaker, the way comic balloons do
        let tip = edge + along * length + normal * halfBase * 0.8
        return .polygon([root + normal * halfBase, tip, root - normal * halfBase])
    }
}
