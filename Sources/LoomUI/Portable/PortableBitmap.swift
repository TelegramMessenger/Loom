#if LOOM_PORTABLE
import Foundation
import LoomCore

public enum LoomBitmap {
    public static func rowBytes(_ width: Int, bytesPerPixel: Int = 4) -> Int { LoomBitmapPlan.rowBytes(width, bytesPerPixel: bytesPerPixel) }

    public static func image(_ pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int, space: LoomColorSpace) -> LoomPixelImage? {
        guard LoomBitmapPlan.holds(pixels.count, width: width, height: height, bytesPerRow: bytesPerRow) else { return nil }
        return LoomPixelGrid(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels).image
    }
}

public func convertPixelsToDisplayColorSpace(source: [UInt8], destination: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, target: DisplayColorTarget = .window) -> LoomColorSpace? { nil }
#endif
