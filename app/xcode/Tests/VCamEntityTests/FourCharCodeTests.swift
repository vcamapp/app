import Testing
import CoreServices
import CoreVideo
import VCamEntity

@Suite
struct FourCharCodeTests {
    @Test
    func unknown() throws {
        let code: FourCharCode = "invalid string"
        #expect(code == FourCharCode(kUnknownType))
    }

    @Test(arguments: [
        ("420v", kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        ("420f", kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
        ("BGRA", kCVPixelFormatType_32BGRA),
    ])
    func readsPixelFormatCodes(string: String, expected: OSType) {
        #expect(FourCharCode(stringLiteral: string) == expected)
    }
}
