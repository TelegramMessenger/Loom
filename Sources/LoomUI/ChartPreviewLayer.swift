import Foundation
import LoomCore

enum ChartPreviewCursor: Equatable {
    case resizeLeftRight
    case openHand
    case pointingHand
}

final class ChartPreviewModel {
    static let sideInset: CGFloat = 16
    static let verticalInset: CGFloat = 1
    static let handleHitRadius: CGFloat = 25
    static let handlePadding: CGFloat = 5

    enum DragMode {
        case lowerHandle(offset: Double)
        case upperHandle(offset: Double)
        case pan(initialRange: ClosedRange<Double>, anchorFraction: Double)
    }

    struct ChromeLayout: Equatable {
        var preview: CGRect
        var leftTint: CGRect
        var rightTint: CGRect
        var frame: CGRect
        var leftHandle: CGRect
        var rightHandle: CGRect
        var handleSize: CGSize
    }

    private let dataCache = ChartDataCache()
    private var preview = ChartPreviewState()
    var data: ChartData { preview.data }
    var chartType: ChartType { preview.chartType }
    var options: ChartOptions { preview.options }
    var range: ClosedRange<Double> { preview.range }
    var visibleMask: [Bool] { preview.visibleMask }
    var pieData: ChartData? { preview.pieData }
    var isPieZoomed: Bool { preview.isPieZoomed }
    var isPaged: Bool { preview.isPaged }
    private var dragMode: DragMode?
    var bounds: CGSize = .zero
    var miniRedraws = 0
    private var lastMiniToken: String?

    var plotData: ChartData { pieData ?? data }
    var plotType: ChartType { isPieZoomed ? .stackedBars : chartType }

    func reset() {
        dataCache.clear()
        preview = ChartPreviewState()
        dragMode = nil
        lastMiniToken = nil
        miniRedraws = 0
    }

    func configure(
        data nextData: ChartData,
        type nextType: ChartType,
        options nextOptions: ChartOptions,
        range configured: Value,
        visible: Value
    ) {
        if preview.configure(data: nextData, type: nextType, options: nextOptions, range: configured, visible: visible) {
            lastMiniToken = nil
            dragMode = nil
        }
    }

    func resolveData(x: Value, series: Value) -> ChartData {
        dataCache.resolve(x: x, series: series)
    }

    func updateRange(_ value: Value) -> Bool {
        preview.updateRange(value)
    }

    func applyInteractiveVisible(_ ids: [String]) {
        preview.applyInteractiveVisible(ids)
        lastMiniToken = nil
    }

    func beginPieZoom(data: ChartData, range: ClosedRange<Double>) {
        preview.beginPieZoom(data: data, range: range)
        lastMiniToken = nil
    }

    func endPieZoom() {
        preview.endPieZoom()
        lastMiniToken = nil
    }

    func setInteractiveRange(_ range: ClosedRange<Double>) {
        preview.setInteractiveRange(range)
    }

    func selectAdjacentPage(_ offset: Int) -> ClosedRange<Double>? {
        guard let pieData else { return nil }
        let center = (range.lowerBound + range.upperBound) / 2
        let index = ChartMath.pagedIndex(center: center, count: pieData.count)
        let next = ChartMath.pagedRange(index: index + offset, count: pieData.count)
        guard next != range else { return nil }
        setInteractiveRange(next)
        return next
    }

    func snapped(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        guard let pieData else { return range }
        let center = (range.lowerBound + range.upperBound) / 2
        return ChartMath.pagedRange(index: ChartMath.pagedIndex(center: center, count: pieData.count), count: pieData.count)
    }

    func previewRect() -> CGRect {
        CGRect(
            x: ChartPreviewModel.sideInset,
            y: ChartPreviewModel.verticalInset,
            width: max(1, bounds.width - ChartPreviewModel.sideInset * 2),
            height: max(1, bounds.height - ChartPreviewModel.verticalInset * 2)
        )
    }

    func miniPlotInput(scale: CGFloat) -> ChartPlotInput? {
        let data = plotData
        let chartType = plotType
        guard !data.isEmpty else { return nil }
        let pr = previewRect()
        guard pr.width > 1, pr.height > 1 else { return nil }
        let type: ChartType = chartType == .pie ? .percent : chartType == .bars ? .stackedBars : chartType
        let weights = data.series.indices.map { $0 < visibleMask.count && !visibleMask[$0] ? 0.0 : 1.0 }
        let yBounds = ChartMath.visibleYRange(data: data, type: type, visible: visibleMask, weights: weights, window: 0..<data.count, dualAxis: options.dualAxis)
        return ChartPlotInput(
            data: data, type: type, size: pr.size, scale: max(1, scale), range: 0...1,
            left: yBounds.left, right: yBounds.right, weights: weights, preview: true
        )
    }

    func noteMiniRedraw(token: String) -> Bool {
        guard token != lastMiniToken else { return false }
        lastMiniToken = token
        miniRedraws += 1
        return true
    }

    func chromeLayout() -> ChromeLayout {
        let pr = previewRect()
        let selMin = CGFloat(range.lowerBound) * pr.width
        let selMax = CGFloat(range.upperBound) * pr.width
        let selW = max(0, selMax - selMin)
        let tintInset: CGFloat = 10
        let isGlass = options.style.isGlass
        let handleWidth: CGFloat = isGlass ? 8 : 2
        let handleHeight: CGFloat = isGlass ? max(0, pr.height - 8) : 16
        let handleY = floor((pr.height - handleHeight) * 0.5)
        let size = CGSize(width: handleWidth, height: handleHeight)
        let padding = ChartPreviewModel.handlePadding
        return ChromeLayout(
            preview: pr,
            leftTint: CGRect(x: 0, y: 0, width: selMin + tintInset, height: pr.height),
            rightTint: CGRect(x: selMax - tintInset, y: 0, width: pr.width - selMax + tintInset, height: pr.height),
            frame: CGRect(x: pr.minX + selMin, y: pr.minY, width: selW, height: pr.height),
            leftHandle: CGRect(origin: CGPoint(x: 4, y: handleY), size: size).insetBy(dx: -padding, dy: -padding),
            rightHandle: CGRect(origin: CGPoint(x: selW - 4 - handleWidth, y: handleY), size: size).insetBy(dx: -padding, dy: -padding),
            handleSize: size
        )
    }

    func hitsLowerHandle(_ x: CGFloat, _ selMinX: CGFloat, _ selMaxX: CGFloat) -> Bool {
        let hitR = ChartPreviewModel.handleHitRadius
        return x - selMinX > -hitR * 1.5 && x - selMinX < min(hitR / 2, (selMaxX - selMinX) / 4)
    }

    func hitsUpperHandle(_ x: CGFloat, _ selMinX: CGFloat, _ selMaxX: CGFloat) -> Bool {
        let hitR = ChartPreviewModel.handleHitRadius
        return selMaxX - x > -hitR * 1.5 && selMaxX - x < min(hitR / 2, (selMaxX - selMinX) / 4)
    }

    func beginDrag(at point: CGPoint, clickCount: Int) -> ClosedRange<Double>? {
        let pr = previewRect()
        guard pr.width > 1 else { return nil }
        if clickCount >= 2 && !isPaged {
            dragMode = nil
            setInteractiveRange(0...1)
            return range
        }
        let frac = Double((point.x - pr.minX) / pr.width)
        let selMinX = pr.minX + CGFloat(range.lowerBound) * pr.width
        let selMaxX = pr.minX + CGFloat(range.upperBound) * pr.width

        if !isPaged && hitsUpperHandle(point.x, selMinX, selMaxX) {
            dragMode = .upperHandle(offset: frac - range.upperBound)
            return nil
        }
        if !isPaged && hitsLowerHandle(point.x, selMinX, selMaxX) {
            dragMode = .lowerHandle(offset: frac - range.lowerBound)
            return nil
        }
        if point.x >= selMinX && point.x <= selMaxX {
            dragMode = .pan(initialRange: range, anchorFraction: frac)
            return nil
        }
        let halfSpan = (range.upperBound - range.lowerBound) * 0.5
        var lo = frac - halfSpan
        var hi = frac + halfSpan
        if lo < 0 { hi -= lo; lo = 0 }
        if hi > 1 { lo -= (hi - 1); hi = 1 }
        setInteractiveRange(snapped(max(0, lo)...min(1, hi)))
        dragMode = .pan(initialRange: range, anchorFraction: frac)
        return range
    }

    func continueDrag(to point: CGPoint) -> ClosedRange<Double>? {
        guard let mode = dragMode else { return nil }
        let pr = previewRect()
        guard pr.width > 1 else { return nil }
        let frac = Double((point.x - pr.minX) / pr.width)
        let minSpan = max(0.01, options.minRange)
        let candidate: ClosedRange<Double>
        switch mode {
        case let .lowerHandle(offset):
            let lo = min(range.upperBound - minSpan, max(0, frac - offset))
            candidate = lo...range.upperBound
        case let .upperHandle(offset):
            let hi = max(range.lowerBound + minSpan, min(1, frac - offset))
            candidate = range.lowerBound...hi
        case let .pan(initial, anchor):
            let delta = frac - anchor
            let span = initial.upperBound - initial.lowerBound
            var lo = initial.lowerBound + delta
            lo = max(0, min(1 - span, lo))
            candidate = lo...(lo + span)
        }
        let next = snapped(candidate)
        guard abs(next.lowerBound - range.lowerBound) > 1e-5 || abs(next.upperBound - range.upperBound) > 1e-5 else {
            return nil
        }
        setInteractiveRange(next)
        return next
    }

    func endDrag() {
        dragMode = nil
    }

    func cursor(at point: CGPoint) -> ChartPreviewCursor? {
        let pr = previewRect()
        guard pr.contains(point) else { return nil }
        let selMinX = pr.minX + CGFloat(range.lowerBound) * pr.width
        let selMaxX = pr.minX + CGFloat(range.upperBound) * pr.width
        if !isPaged && (hitsLowerHandle(point.x, selMinX, selMaxX) || hitsUpperHandle(point.x, selMinX, selMaxX)) {
            return .resizeLeftRight
        }
        if point.x >= selMinX && point.x <= selMaxX {
            return .openHand
        }
        return .pointingHand
    }
}
