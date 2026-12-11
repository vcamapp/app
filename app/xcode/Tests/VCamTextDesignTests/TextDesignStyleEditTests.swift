import Testing
import VCamTextDesign

@Suite
struct TextDesignStyleEditTests {
    @Test
    func addsShadowsUpToTheLimit() {
        var design = TextDesignPreset.subtitle.design
        design.shadows = []
        for _ in 0...TextDesign.maximumShadows {
            design.addShadow()
        }
        #expect(design.shadows.count == TextDesign.maximumShadows)
        #expect(design.shadows[0] == .init(color: .black, offsetX: 0.05, offsetY: 0.07, blur: 0))
        #expect(design.shadows[1] == .init(color: .white, offsetX: 0, offsetY: 0, blur: 0.2))
        design.removeShadow(at: 0)
        design.removeShadow(at: 5)
        #expect(design.shadows.count == TextDesign.maximumShadows - 1)
        #expect(design.shadows[0].color == .white)
    }

    @Test
    func outlineCountAddsInnerFirst() {
        var design = TextDesignPreset.subtitle.design
        design.outlineCount = 0
        #expect(design.outlines.isEmpty)
        design.outlineCount = 2
        #expect(design.outlines == [.init(color: .black, width: 0.12), .init(color: .white, width: 0.08)])
        design.outlineCount = 1
        #expect(design.outlines == [.init(color: .black, width: 0.12)])
    }

    @Test
    func togglesGradientFromPrimary() {
        var fill = TextDesign.Fill.solid(.yellow)
        fill.isGradient = true
        #expect(fill == .gradient(.init(colors: [.yellow, .red])))
        fill.isGradient = false
        #expect(fill == .solid(.yellow))
        fill = .solid(.sky)
        fill.isGradient = true
        #expect(fill == .gradient(.init(colors: [.sky, .yellow])))
    }

    @Test
    func editsGradientColors() {
        var gradient = TextDesign.Gradient(colors: [.white, .yellow], kind: .radial, angle: 45)
        gradient.addColor()
        #expect(gradient == .init(colors: [.white, .yellow, .black], kind: .radial, angle: 45))
        gradient.addColor()
        gradient.addColor()
        #expect(gradient.stops.count == TextDesign.Gradient.maximumStops)
        gradient.setColor(.green, at: 0)
        #expect(gradient.sortedStops.first?.color == .green)
        gradient.removeLastColor()
        gradient.removeLastColor()
        gradient.removeLastColor()
        #expect(gradient == .init(colors: [.green, .yellow], kind: .radial, angle: 45))
    }

    @Test
    func plateKindKeepsColorAndFitsTheShape() {
        var design = TextDesignPreset.subtitle.design
        design.fill = .solid(.white)
        design.plate = nil
        design.plateKind = .balloon
        #expect(design.plate?.color == .black)
        #expect(design.plate?.border == .black)
        #expect(design.plate?.tail == .bottomLeading)
        design.plate?.color = .red
        design.plateKind = .band
        #expect(design.plate?.color == .red)
        #expect(design.plate?.border == nil && design.plate?.tail == nil)
        design.plate?.spansPicture = true
        design.plateKind = .lines
        #expect(design.plate?.spansPicture == false)
        design.plate?.hasBorder = true
        #expect(design.plate?.border == .black)
        design.plateKind = nil
        #expect(design.plate == nil)
    }
}
