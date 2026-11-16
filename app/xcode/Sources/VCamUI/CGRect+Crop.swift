import CoreGraphics

extension CGRect {
    /// The crop picked on a preview of `previewSize`, in fractions of the source. The whole source when the preview
    /// has no size yet, since dividing by zero leaves NaN that can't be saved or turned into a pixel size
    func normalizedCrop(previewSize: CGSize) -> CGRect {
        let crop = applying(.init(scaleX: 1 / previewSize.width, y: 1 / previewSize.height))
        guard crop.minX.isFinite, crop.minY.isFinite, crop.width.isFinite, crop.height.isFinite else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        return crop
    }
}
