import Testing

@testable import VCamTextDesign

@Suite
struct TextDesignStepsTests {
    @Test
    func rangedStepsSpanTheirRanges() {
        #expect(TextDesignSteps.width.first == Float(TextDesign.widthRange.lowerBound))
        #expect(TextDesignSteps.width.last == Float(TextDesign.widthRange.upperBound))
        #expect(TextDesignSteps.tracking.first == Float(TextDesign.trackingRange.lowerBound))
        #expect(TextDesignSteps.lineSpacing.last == Float(TextDesign.lineSpacingRange.upperBound))
        #expect(TextDesignSteps.emboldening.last == 0.08)
    }
}
