import Testing
import VCamTextDesign

@Suite
struct TextContentTests {
    private let red = TextColor.palette[3]
    private func run(_ location: Int, _ length: Int) -> TextContent.ColorRun {
        TextContent.ColorRun(location: location, length: length, color: red)
    }

    @Test func runsAfterTheChangeShift() {
        let content = TextContent("Hello world", colorRuns: [run(0, 5), run(6, 5)])
        #expect(content.edited(to: "Hello big world").colorRuns == [run(0, 5), run(10, 5)])
    }

    @Test func typingAtTheEndOfARunExtendsIt() {
        let content = TextContent("ab", colorRuns: [run(0, 1), run(1, 1)])
        #expect(content.edited(to: "aXb").colorRuns == [run(0, 2), run(2, 1)])
    }

    @Test func deletionTrimsRuns() {
        let content = TextContent("abcdef", colorRuns: [run(1, 3), run(4, 1)])
        #expect(content.edited(to: "af").colorRuns.isEmpty)
        #expect(content.edited(to: "abef").colorRuns == [run(1, 1), run(2, 1)])
    }

    @Test func surrogatePairsStayWhole() {
        let content = TextContent("😀a", colorRuns: [run(2, 1)])
        #expect(content.edited(to: "😃a").colorRuns == [run(2, 1)])
    }

    @Test func coloringSplitsOverlappingRuns() {
        let content = TextContent("abcdef", colorRuns: [run(0, 6)])
        let blue = TextColor.palette[5]
        let colored = content.colored(2..<4, with: blue)
        #expect(colored.colorRuns == [run(0, 2), TextContent.ColorRun(location: 2, length: 2, color: blue), run(4, 2)])
    }
}
