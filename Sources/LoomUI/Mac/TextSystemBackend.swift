import Foundation
import LoomCore

extension TextSystem {
    private static let fieldMetricsLock = NSLock()
    private static var fieldMetricsCache: [String: (height: CGFloat, baseline: CGFloat)] = [:]

    static func fieldMetrics(_ font: LoomFont) -> (height: CGFloat, baseline: CGFloat)? {
        let key = font.fontName + "|" + String(Double(font.pointSize))
        fieldMetricsLock.lock()
        let cached = fieldMetricsCache[key]
        fieldMetricsLock.unlock()
        if let cached { return cached }
        guard Thread.isMainThread else { return nil }
        let metrics = LoomCoreTextBackend.singleLineFieldMetrics(font)
        fieldMetricsLock.lock()
        if fieldMetricsCache.count > 64 { fieldMetricsCache.removeAll() }
        fieldMetricsCache[key] = metrics
        fieldMetricsLock.unlock()
        return metrics
    }
}
