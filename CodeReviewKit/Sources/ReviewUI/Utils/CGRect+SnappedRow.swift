import CoreGraphics

extension CGRect {
    /// One row's fill rect between `index` and the next, with both edges snapped to whole device
    /// pixels — so adjacent rows meet exactly and the seam between them has nothing for the
    /// renderer's antialiasing to vary between runs (review finding on #188). A no-op at an
    /// integral pitch, since both edges already land on a pixel boundary.
    static func row(_ index: Int, height: CGFloat, width: CGFloat, scale: CGFloat) -> CGRect {
        let top = (CGFloat(index) * height * scale).rounded() / scale
        let bottom = (CGFloat(index + 1) * height * scale).rounded() / scale
        return CGRect(x: 0, y: top, width: width, height: bottom - top)
    }
}
