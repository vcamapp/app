import CoreGraphics

/// The RGBA context text is drawn into
public enum TextBitmap {
    public static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// A premultiplied context that starts out transparent. Passing `image` matches its color space and depth
    /// (so the colors don't shift when the two are composited).
    public static func makeContext(width: Int, height: Int, like image: CGImage? = nil) -> CGContext? {
        if let image, let space = image.colorSpace, space.model == .rgb,
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: image.bitsPerComponent,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: image.bitmapInfo.rawValue
            )
        {
            return context
        }
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}
