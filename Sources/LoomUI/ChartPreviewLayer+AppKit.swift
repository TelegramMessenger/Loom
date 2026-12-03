#if os(macOS)
import LoomPlatform

extension ChartPreviewLayer {
    func cursor(at point: CGPoint) -> NSCursor? {
        let pr = previewRect()
        guard pr.contains(point) else { return nil }
        let selMinX = pr.minX + CGFloat(range.lowerBound) * pr.width
        let selMaxX = pr.minX + CGFloat(range.upperBound) * pr.width
        let hitR = ChartPreviewLayer.handleHitRadius
        if !isPaged && (abs(selMinX - point.x - hitR / 2) < hitR || abs(selMaxX - point.x + hitR / 2) < hitR) {
            return .resizeLeftRight
        }
        if point.x >= selMinX && point.x <= selMaxX {
            return .openHand
        }
        return .pointingHand
    }
}
#endif
