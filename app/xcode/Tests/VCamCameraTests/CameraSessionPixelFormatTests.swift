import CoreVideo
import Testing
import VCamCamera

@Suite
struct CameraSessionPixelFormatTests {
    @Test
    func followsVideoRangeCamera() {
        let format = CameraSession.pixelFormat(deviceMediaSubType: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        #expect(format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    }

    @Test
    func staysFullRangeForOtherCameras() {
        for subType in [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_32BGRA, kCVPixelFormatType_422YpCbCr8] {
            #expect(CameraSession.pixelFormat(deviceMediaSubType: subType) == CameraSession.defaultPixelFormat)
        }
        #expect(CameraSession.pixelFormat(deviceMediaSubType: nil) == CameraSession.defaultPixelFormat)
    }
}
