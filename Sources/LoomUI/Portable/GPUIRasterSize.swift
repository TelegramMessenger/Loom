import Foundation

struct GPUIRasterSize {
    static let maximumSide = 8192
    static let maximumPixels = 33_554_432

    let width: Int
    let height: Int
    let fit: CGFloat

    init(width: Int, height: Int) {
        let pixels = CGSize(width: width, height: height)
        fit = Self.scaleToFit(pixels)
        self.width = max(1, Int(pixels.width * fit))
        self.height = max(1, Int(pixels.height * fit))
    }

    init?(readback points: CGSize, scale: CGFloat = 1) {
        let density = max(1, scale)
        let pixels = CGSize(width: points.width * density, height: points.height * density)
        guard pixels.width > 0, pixels.height > 0, pixels.width.isFinite, pixels.height.isFinite else { return nil }
        fit = Self.scaleToFit(pixels)
        let rounding: FloatingPointRoundingRule = fit < 1 ? .down : .up
        width = max(1, Int((pixels.width * fit).rounded(rounding)))
        height = max(1, Int((pixels.height * fit).rounded(rounding)))
    }

    private static func scaleToFit(_ pixels: CGSize) -> CGFloat {
        min(1, CGFloat(maximumSide) / max(pixels.width, pixels.height),
            (CGFloat(maximumPixels) / (pixels.width * pixels.height)).squareRoot())
    }
}
