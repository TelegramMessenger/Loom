import Foundation
import CoreText
import LoomCore

extension TextSystem {
    static func prepareGlyphDrawing(emphasized: Bool) {
        guard let context = LoomRasterSpace.context(width: 16, height: 16) else { return }
        context.setAllowsFontSmoothing(false)
        func draw(_ weight: LoomFontWeight) {
            let font = LoomFont.systemFont(ofSize: LoomFont.systemFontSize, weight: weight)
            context.textPosition = CGPoint(x: 0, y: 3)
            CTLineDraw(LoomCoreTextBackend.line("…", font: font), context)
        }
        draw(.regular)
        if emphasized { draw(.semibold) }
    }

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
