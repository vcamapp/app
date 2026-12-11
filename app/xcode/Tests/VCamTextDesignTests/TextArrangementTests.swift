import Testing
import VCamTextDesign

@Suite
struct TextArrangementTests {
    private func arrange(
        _ lengths: [Double],
        design: TextDesign = TextDesignPreset.subtitle.design,
        pictureWidth: Double? = nil
    ) -> TextArrangement {
        TextArrangement(lengths: lengths, ascent: 30, descent: 10, design: design, fontSize: 40, pictureWidth: pictureWidth)
    }

    @Test
    func centersLinesTopToBottom() {
        var design = TextDesignPreset.subtitle.design
        design.outlines = []
        let arrangement = arrange([200, 100], design: design)

        #expect(arrangement.origins.count == 2)
        #expect(arrangement.origins[0].y > arrangement.origins[1].y)
        #expect(arrangement.origins[0].x == -100)
        #expect(arrangement.origins[1].x == -50)
        #expect(arrangement.textRect.width == 200)
        #expect(arrangement.textRect.midY == 0)
    }

    @Test
    func lineBandsFollowEachLine() {
        let arrangement = arrange([300, 0, 40], design: TextDesignPreset.highlight.design)

        #expect(arrangement.lineRects.map(\.width) == [300, 40])
        #expect(arrangement.plate?.parts.count == 2)
    }

    @Test
    func pictureSpanningBandMatchesPictureWidth() {
        let design = TextDesignPreset.captionMeme.design

        #expect(arrange([80], design: design, pictureWidth: 1000).content.width == 1000)
        #expect(arrange([80], design: design).content.width < 300)
    }

    @Test
    func wideBalloonHugsTextHorizontally() {
        var design = TextDesignPreset.balloon.design
        design.plate?.tail = nil
        var plain = design
        plain.plate = nil
        let balloon = arrange([400], design: design)
        let bare = arrange([400], design: plain)

        #expect(balloon.content.width < bare.content.width * 1.35)
        #expect(balloon.content.height > bare.content.height * 1.6)
    }

    @Test
    func verticalColumnsGoRightToLeft() {
        var design = TextDesignPreset.subtitle.design
        design.isVertical = true
        let arrangement = arrange([200, 100], design: design)

        #expect(arrangement.origins[0].x > arrangement.origins[1].x)
        #expect(arrangement.textRect.height == 200)
    }

    @Test
    func imageContainsOuterShadow() {
        var design = TextDesignPreset.subtitle.design
        design.outlines = []
        let plain = arrange([100], design: design)
        design.shadows = [.init(color: .black, offsetX: 1, offsetY: 0, blur: 0)]
        let shadowed = arrange([100], design: design)

        #expect(shadowed.imageWidth >= plain.imageWidth + 80)
        #expect(shadowed.imageHeight == plain.imageHeight)
    }

    @Test
    func outlineExtentsAccumulateOutward() {
        var design = TextDesignPreset.subtitle.design
        design.emboldening = 0.05
        design.outlines = [.init(color: .white, width: 0.1), .init(color: .black, width: 0.2)]
        let extents = arrange([100], design: design).outlineExtents

        #expect(extents.count == 2)
        #expect(abs(extents[0] - 6) < 1e-9)
        #expect(abs(extents[1] - 14) < 1e-9)
    }

    @Test
    func gradientSpansTextRect() {
        var design = TextDesignPreset.subtitle.design
        design.outlines = []
        design.fill = .gradient(.init(colors: [.white, .black], angle: 90))
        let linear = arrange([200], design: design)
        guard case .linear(let line) = linear.gradient else {
            Issue.record("not linear")
            return
        }
        #expect(abs(line.start.x) < 1e-9 && abs(line.end.x) < 1e-9)
        #expect(abs(line.start.y - linear.textRect.maxY) < 1e-9)
        #expect(abs(line.end.y - linear.textRect.minY) < 1e-9)

        design.fill = .gradient(.init(colors: [.white, .black], kind: .radial))
        let radial = arrange([200], design: design)
        guard case .radial(let circle) = radial.gradient else {
            Issue.record("not radial")
            return
        }
        let rect = radial.textRect
        #expect(abs(circle.radius - (rect.width * rect.width + rect.height * rect.height).squareRoot() / 2) < 1e-9)

        design.fill = .solid(.white)
        #expect(arrange([200], design: design).gradient == nil)
    }
}
