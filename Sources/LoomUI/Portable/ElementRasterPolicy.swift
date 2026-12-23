import Foundation

public enum LoomRasterPolicy {
    public static func fitsLimit(pixelWidth: Int, pixelHeight: Int, limit: Int) -> Bool {
        guard pixelWidth > 0, pixelHeight > 0, limit > 0 else { return false }
        let (product, overflow) = pixelWidth.multipliedReportingOverflow(by: pixelHeight)
        return !overflow && product <= limit
    }

    public static func captureRect(pixelWidth: Int, pixelHeight: Int, limit: Int) -> CGRect? {
        guard fitsLimit(pixelWidth: pixelWidth, pixelHeight: pixelHeight, limit: limit) else { return nil }
        return CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
    }
}
