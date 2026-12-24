import AppKit
import SwiftUI
import Testing
import VCamEntity
@testable import VCamUI

@Suite
struct VCamColorTests {
    @Test(arguments: [
        NSColor(deviceWhite: 0.5, alpha: 1),
        NSColor(genericGamma22White: 0.5, alpha: 1),
        NSColor(deviceCyan: 0.1, magenta: 0.4, yellow: 0.3, black: 0.1, alpha: 1),
        NSColor.systemRed,
        NSColor.labelColor,
    ])
    func aColorThatIsNotRGBIsConverted(picked: NSColor) throws {
        let expected = try #require(picked.usingColorSpace(.sRGB))
        let color = VCamColor(color: Color(nsColor: picked))
        #expect(abs(color.red - Float(expected.redComponent)) < 0.01)
        #expect(abs(color.green - Float(expected.greenComponent)) < 0.01)
        #expect(abs(color.blue - Float(expected.blueComponent)) < 0.01)
        #expect(abs(color.alpha - Float(expected.alphaComponent)) < 0.01)
    }

    @Test
    func aColorSurvivesTheRoundTripThroughThePicker() {
        let original = VCamColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 0.5)
        let color = VCamColor(color: original.color)
        #expect(abs(color.red - original.red) < 0.001)
        #expect(abs(color.green - original.green) < 0.001)
        #expect(abs(color.blue - original.blue) < 0.001)
        #expect(abs(color.alpha - original.alpha) < 0.001)
    }
}
