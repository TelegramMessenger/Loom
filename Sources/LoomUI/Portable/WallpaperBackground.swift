import Foundation
import LoomCore

enum LoomWallpaperBackground {
    static let stops = 9

    static func pointSize(_ image: LoomPixelImage?, scale: CGFloat) -> CGSize {
        guard let image else { return .zero }
        let s = max(1, scale)
        return CGSize(width: CGFloat(image.width) / s, height: CGFloat(image.height) / s)
    }

    static func ramp(from: [CGFloat], to: [CGFloat]) -> [(location: Double, components: [CGFloat])] {
        (0 ..< stops).map { index in
            let f = CGFloat(index) / CGFloat(stops - 1)
            return (Double(f), from.indices.map { from[$0] + (to[$0] - from[$0]) * f })
        }
    }

    static func centered(_ size: CGSize, in bounds: CGSize) -> CGRect {
        CGRect(x: floor((bounds.width - size.width) / 2), y: floor((bounds.height - size.height) / 2), width: size.width, height: size.height)
    }

    static func filling(_ bounds: CGSize, with source: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return bounds }
        return scaled(source, by: max(bounds.width / source.width, bounds.height / source.height))
    }

    static func fitting(_ source: CGSize, in bounds: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return .zero }
        return scaled(source, by: min(bounds.width / source.width, bounds.height / source.height))
    }

    static func linearKey(top: [CGFloat], bottom: [CGFloat], rotation: CGFloat, bounds: CGSize) -> [CGFloat] {
        top + bottom + [rotation, bounds.width, bounds.height]
    }

    static func tileFrames(bounds: CGSize, image: CGSize, tiled: Bool, fromBottom: Bool) -> [CGRect] {
        let height = bounds.height
        return LoomWallpaperLayout.tileRects(bounds: bounds, image: image, tiled: tiled).map { r in
            fromBottom ? CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) : r
        }
    }

    private static func scaled(_ size: CGSize, by scale: CGFloat) -> CGSize {
        CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
    }
}
