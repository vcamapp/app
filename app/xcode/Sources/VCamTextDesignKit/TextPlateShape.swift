import CoreGraphics
import Foundation
import VCamTextDesign

/// The shape laid behind text (`TextPlateGeometry`) as a Core Graphics path, y-up around the center of the text
struct TextPlateShape {
    /// The outline including the tail
    let path: CGPath

    init(_ geometry: TextPlateGeometry) {
        let parts = geometry.parts.map(Self.path(of:))
        path = parts.dropFirst().reduce(parts.first ?? CGMutablePath()) { $0.union($1) }
    }

    private static func path(of part: TextPlateGeometry.Part) -> CGPath {
        switch part {
        case .roundedRect(let rounded):
            return CGPath(
                roundedRect: rounded.rect.cgRect,
                cornerWidth: rounded.radius,
                cornerHeight: rounded.radius,
                transform: nil
            )
        case .ellipse(let rect):
            return CGPath(ellipseIn: rect.cgRect, transform: nil)
        case .polygon(let points):
            let path = CGMutablePath()
            path.addLines(between: points.map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
            return path
        }
    }
}
