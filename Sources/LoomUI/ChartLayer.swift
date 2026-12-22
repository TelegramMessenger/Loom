import Foundation
import LoomCore

enum ChartPresentation: Equatable {
    case error
    case loading
    case chart
}

struct ChartLayerAxisFrames: Equatable {
    var plotRect: CGRect
    var gridFrames: [CGRect]
    var baseline: CGRect
    var leftTickFrames: [CGRect]
    var rightTickFrames: [CGRect]
    var xTickFrames: [CGRect]
    var usesBarGrid: Bool
}

struct ChartTooltipRow: Equatable {
    var prefix: String
    var label: String
    var value: String
    var currencyIcon: String
    var seriesIndex: Int?
}

struct ChartTooltipContent: Equatable {
    var header: String
    var rows: [ChartTooltipRow]
    var showChevron: Bool
}

final class ChartLayerModel {
    static let topInset: CGFloat = 40
    static let bottomInset: CGFloat = 35
    static let sideInset: CGFloat = 16
    static let zoomOutRectHeight: CGFloat = 26

    struct PlotViewport: Equatable {
        let range: ClosedRange<Double>
        let left: ClosedRange<Double>
        let right: ClosedRange<Double>?
        let leftTicks: [ChartYTick]
        let rightTicks: [ChartYTick]
    }

    enum ClickAction: Equatable {
        case none
        case zoomOut
        case zoom(x: Double, index: Int)
        case internalHandled
    }

    private let dataCache = ChartDataCache()
    private(set) var data: ChartData = .empty
    private(set) var chartType: ChartType = .line
    private(set) var options = ChartOptions()
    private(set) var palette = ChartPalette.light
    private var selection = ChartRangeSelection()
    private var configuredRange: Value = .null
    private(set) var animatedRange: ClosedRange<Double>?
    private(set) var visibleMask: [Bool] = []
    private var interactiveVisibleOverride: [String]?
    private(set) var pieZoom: PieZoomState?
    private(set) var hoveredIndex: Int?
    private(set) var hoveredPieSlice: Int?
    private(set) var cachedPieSlices: [ChartPieSlice] = []
    var zoomOutButtonFrame: CGRect = .zero
    private(set) var currentWeights: [Double] = []
    private(set) var targetWeights: [Double] = []
    private(set) var leftScale = ChartMath.verticalScale(range: 0...0, plotHeight: 0)
    private(set) var rightScale: ChartVerticalScale?
    private(set) var axisScaleHeight: CGFloat = 0
    private(set) var leftTicks: [ChartYTick] = []
    private(set) var rightTicks: [ChartYTick] = []
    private var tickCurrency = ""
    private var tickRate = 0.0
    private(set) var currentLeftRange: ClosedRange<Double> = 0...1
    private(set) var targetLeftRange: ClosedRange<Double> = 0...1
    private(set) var currentRightRange: ClosedRange<Double>?
    private(set) var targetRightRange: ClosedRange<Double>?
    private(set) var currentPiePop: [Double] = []
    private(set) var hasRenderedOnce = false
    private(set) var lastFrameTime: Double = 0
    private(set) var animating = false
    var bounds: CGSize = .zero
    var reduceMotion = false
    var presentedRange: ClosedRange<Double>?

    var isAnimating: Bool { animating }
    var isEffectivelyZoomed: Bool { options.zoomed || pieZoom != nil }

    var effectiveType: ChartType {
        if pieZoom != nil { return .pie }
        if options.style == .glassFill && chartType == .line { return .area }
        return chartType
    }

    var effectiveRange: ClosedRange<Double> {
        animatedRange ?? targetRange
    }

    var targetRange: ClosedRange<Double> { pieZoom?.range ?? selection.range }
    var leadingInterval: Double { effectiveType.usesTrailingBuckets ? data.stepInterval : 0 }
    var plotXMin: Double { data.xMin - leadingInterval }

    var viewport: PlotViewport {
        PlotViewport(range: effectiveRange, left: currentLeftRange, right: currentRightRange, leftTicks: leftTicks, rightTicks: rightTicks)
    }

    var presentation: ChartPresentation {
        if !options.error.isEmpty { return .error }
        if options.loading { return .loading }
        return .chart
    }

    func reset() {
        stopTicking()
        dataCache.clear()
        data = .empty
        chartType = .line
        options = ChartOptions()
        selection = ChartRangeSelection()
        configuredRange = .null
        animatedRange = nil
        visibleMask = []
        interactiveVisibleOverride = nil
        pieZoom = nil
        hoveredIndex = nil
        hoveredPieSlice = nil
        cachedPieSlices = []
        currentWeights = []
        targetWeights = []
        currentLeftRange = 0...1
        targetLeftRange = 0...1
        currentRightRange = nil
        targetRightRange = nil
        currentPiePop = []
        hasRenderedOnce = false
        zoomOutButtonFrame = .zero
        presentedRange = nil
    }

    func resolveData(x: Value, series: Value) -> ChartData {
        dataCache.resolve(x: x, series: series)
    }

    func configure(
        data nextData: ChartData,
        type nextType: ChartType,
        options nextOpts: ChartOptions,
        range configured: Value,
        visible: Value,
        palette: ChartPalette
    ) -> (changedData: Bool, animate: Bool, reveal: Bool) {
        self.palette = palette
        configuredRange = configured
        let nextRange = ChartRange.parse(configuredRange, minRange: nextOpts.minRange)
        let previousRange = effectiveRange
        let change = ChartInteractiveModel(data: data, type: chartType, options: options, nextData: nextData, nextType: nextType,
                                           nextOptions: nextOpts, rendered: hasRenderedOnce, reduceMotion: reduceMotion,
                                           overrideIDs: &interactiveVisibleOverride)
        if change.changedData {
            pieZoom = nil
            clearHover()
        }
        selection.configure(nextRange, zoomed: nextOpts.zoomed, changedData: change.changedData)
        data = nextData
        chartType = nextType
        options = nextOpts
        visibleMask = ChartInteractiveModel.visibility(visible, overrideIDs: interactiveVisibleOverride, series: nextData.series)
        if change.animate && !change.changedData && pieZoom == nil && previousRange != targetRange {
            animatedRange = previousRange
        } else if change.changedData || !change.animate {
            animatedRange = nil
        }
        syncTargets(animate: change.animate)
        return (change.changedData, change.animate, change.reveal)
    }

    func updateRange(_ value: Value) -> Bool {
        let previous = effectiveRange
        guard ChartInteractiveModel.updateRange(value, configured: &configuredRange, previous: previous, selection: &selection,
                                                options: options, pie: pieZoom != nil) else { return false }
        let animate = ChartInteractiveModel.animates(options, rendered: hasRenderedOnce, reduceMotion: reduceMotion)
        if animate { animatedRange = previous }
        syncTargets(animate: animate)
        return true
    }

    func applyInteractiveRange(_ newRange: ClosedRange<Double>, dragging: Bool = false) -> Bool {
        guard newRange != targetRange || animatedRange != nil else { return false }
        animatedRange = nil
        if pieZoom != nil {
            pieZoom?.range = newRange
            clearHover()
        } else {
            selection.select(newRange)
        }
        let dragPlot = dragging && effectiveType != .pie && hasRenderedOnce && !options.loading && options.error.isEmpty
        syncTargets(animate: !dragPlot && hasRenderedOnce && options.animated && !reduceMotion, syncWeights: false)
        return dragPlot
    }

    func applyInteractiveVisible(_ ids: [String]) {
        visibleMask = ChartInteractiveModel.applyInteractiveVisible(ids, overrideIDs: &interactiveVisibleOverride, series: data.series)
        syncTargets(animate: ChartInteractiveModel.animates(options, rendered: hasRenderedOnce, reduceMotion: reduceMotion))
    }

    func plotRect() -> CGRect {
        let top: CGFloat = options.header ? ChartLayerModel.topInset : 12
        let bottom = ChartLayerModel.bottomInset
        return CGRect(
            x: ChartLayerModel.sideInset,
            y: top,
            width: max(1, bounds.width - ChartLayerModel.sideInset * 2),
            height: max(1, bounds.height - top - bottom)
        )
    }

    func hover(at point: CGPoint?) -> (changed: Bool, redrawBars: Bool, startPieAnimation: Bool) {
        guard let point, !options.loading, options.error.isEmpty, !data.isEmpty else {
            let had = hoveredIndex != nil || hoveredPieSlice != nil
            clearHover()
            return (had, had && (effectiveType == .bars || effectiveType == .stackedBars || effectiveType == .pie), false)
        }
        let pr = plotRect()
        if effectiveType == .pie {
            let center = CGPoint(x: pr.width * 0.5, y: pr.height * 0.5)
            let radius = min(pr.width, pr.height) / 2
            let local = CGPoint(x: point.x - pr.minX, y: point.y - pr.minY)
            refreshPieSlices()
            let slice = ChartMath.hitTestPie(point: local, center: center, radius: radius, slices: cachedPieSlices)
            if slice != hoveredPieSlice {
                hoveredPieSlice = slice
                hoveredIndex = nil
                let animate = options.animated && !reduceMotion
                if !animate {
                    currentPiePop = cachedPieSlices.indices.map { $0 == slice ? 1.0 : 0.0 }
                }
                return (true, true, animate)
            }
            return (false, false, false)
        }

        guard pr.insetBy(dx: -8, dy: 0).contains(point) else {
            let had = hoveredIndex != nil || hoveredPieSlice != nil
            clearHover()
            return (had, had && (effectiveType == .bars || effectiveType == .stackedBars || effectiveType == .pie), false)
        }
        let normX = pr.width > 0 ? Double((point.x - pr.minX) / pr.width) : 0
        let stepOffset = effectiveType == .step && options.dualAxis
        let redrawsBars = effectiveType == .bars || effectiveType == .stackedBars
        let displayed = redrawsBars ? nil : presentedRange
        let hit = ChartMath.hitTestCartesian(
            x: data.x,
            range: displayed ?? effectiveRange,
            normalizedX: normX,
            stepInterval: data.stepInterval,
            stepMidpointOffset: stepOffset,
            leadingInterval: leadingInterval
        )
        let newIndex = hit?.index
        if newIndex != hoveredIndex {
            hoveredIndex = newIndex
            hoveredPieSlice = nil
            return (true, redrawsBars, false)
        }
        return (false, false, false)
    }

    func clearHover() {
        hoveredIndex = nil
        hoveredPieSlice = nil
    }

    func click(at point: CGPoint, tooltipFrame: CGRect?, tooltipHidden: Bool) -> ClickAction {
        guard !options.loading, options.error.isEmpty, !data.isEmpty else { return .none }
        if isEffectivelyZoomed && zoomOutButtonFrame.insetBy(dx: -6, dy: -6).contains(point) {
            if pieZoom != nil {
                clearHover()
                pieZoom = nil
                syncTargets(animate: options.animated && !reduceMotion)
                return .internalHandled
            }
            return .zoomOut
        }

        let overTooltip = tooltipFrame.map { !tooltipHidden && $0.contains(point) } ?? false
        if !overTooltip {
            _ = hover(at: point)
        }

        if effectiveType == .percent && options.zoomToPie, let idx = hoveredIndex, idx < data.count {
            let window = ChartMath.pieZoomWindow(around: idx, count: data.count)
            let zoomData = ChartData(x: Array(data.x[window]), series: data.series.map { series in
                ChartSeries(id: series.id, name: series.name, color: series.color, darkColor: series.darkColor, values: Array(series.values[window]))
            })
            let newRange = ChartMath.pagedRange(index: idx - window.lowerBound, count: zoomData.count)
            animatedRange = nil
            pieZoom = PieZoomState(data: zoomData, range: newRange)
            hoveredIndex = nil
            syncTargets(animate: options.animated && !reduceMotion)
            return .internalHandled
        }

        if options.zoomable && !isEffectivelyZoomed, let idx = hoveredIndex, idx < data.count {
            return .zoom(x: data.x[idx], index: idx)
        }
        return .none
    }

    func syncTargets(animate: Bool, syncWeights: Bool = true) {
        if syncWeights {
            targetWeights = visibleMask.map { $0 ? 1 : 0 }
            if currentWeights.count != targetWeights.count { currentWeights = targetWeights }
        }

        let height = plotRect().height
        axisScaleHeight = height
        let window = ChartMath.verticalScaleWindow(x: data.x, range: targetRange, leadingInterval: leadingInterval)
        let yBounds = ChartMath.visibleYRange(
            data: data,
            type: effectiveType,
            visible: visibleMask,
            weights: targetWeights,
            window: window,
            dualAxis: options.dualAxis
        )
        var nextLeftScale = ChartMath.verticalScale(range: yBounds.left, plotHeight: height, percent: effectiveType == .percent)
        var nextRightScale: ChartVerticalScale?
        if let rightBounds = yBounds.right {
            let right = ChartMath.verticalScale(range: rightBounds, plotHeight: height)
            let aligned = ChartMath.alignedVerticalScales(
                left: nextLeftScale,
                right: right,
                leftVisible: visibleMask.first ?? true,
                rightVisible: visibleMask.dropFirst().first ?? true
            )
            nextLeftScale = aligned.left
            nextRightScale = aligned.right
        }
        if nextLeftScale != leftScale || nextRightScale != rightScale || tickCurrency != options.currency || tickRate != options.rate {
            leftScale = nextLeftScale
            rightScale = nextRightScale
            tickCurrency = options.currency
            tickRate = options.rate
            leftTicks = ChartMath.verticalTicks(scale: leftScale, displayedRange: leftScale.range, currency: tickCurrency)
            if !tickCurrency.isEmpty, tickRate > 0 {
                rightTicks = ChartMath.verticalTicks(scale: leftScale, displayedRange: leftScale.range, currency: tickCurrency, rate: tickRate)
            } else if let rightScale {
                rightTicks = ChartMath.verticalTicks(scale: rightScale, displayedRange: rightScale.range)
            } else {
                rightTicks = []
            }
        }
        targetLeftRange = leftScale.range
        targetRightRange = rightScale?.range

        if !animate || !hasRenderedOnce {
            currentWeights = targetWeights
            currentLeftRange = targetLeftRange
            currentRightRange = targetRightRange
            animatedRange = nil
            stopTicking()
        } else if needsAnimation() {
            startTicking()
        } else {
            snapAnimations()
        }
    }

    func needsAnimation() -> Bool {
        if let animatedRange {
            let delta = max(abs(animatedRange.lowerBound - targetRange.lowerBound), abs(animatedRange.upperBound - targetRange.upperBound))
            if delta > 0.0001 { return true }
        }
        if currentWeights.count == targetWeights.count {
            for i in currentWeights.indices where abs(currentWeights[i] - targetWeights[i]) > 0.002 {
                return true
            }
        }
        let leftSpan = max(1e-6, targetLeftRange.upperBound - targetLeftRange.lowerBound)
        if abs(currentLeftRange.lowerBound - targetLeftRange.lowerBound) > leftSpan * 0.002 ||
            abs(currentLeftRange.upperBound - targetLeftRange.upperBound) > leftSpan * 0.002 {
            return true
        }
        if let cr = currentRightRange, let tr = targetRightRange {
            let rightSpan = max(1e-6, tr.upperBound - tr.lowerBound)
            if abs(cr.lowerBound - tr.lowerBound) > rightSpan * 0.002 ||
                abs(cr.upperBound - tr.upperBound) > rightSpan * 0.002 {
                return true
            }
        }
        if effectiveType == .pie && currentPiePop.count == cachedPieSlices.count {
            for i in currentPiePop.indices {
                let target = i == hoveredPieSlice ? 1.0 : 0.0
                if abs(currentPiePop[i] - target) > 0.005 { return true }
            }
        }
        return false
    }

    func startTicking() {
        animating = true
    }

    func stopTicking() {
        animating = false
    }

    func snapAnimations() {
        animatedRange = nil
        currentWeights = targetWeights
        currentLeftRange = targetLeftRange
        currentRightRange = targetRightRange
        if effectiveType == .pie {
            currentPiePop = cachedPieSlices.indices.map { $0 == hoveredPieSlice ? 1.0 : 0.0 }
        }
        stopTicking()
    }

    func stepAnimation(now: Double) {
        let dt = min(0.05, max(0.001, now - lastFrameTime))
        lastFrameTime = now
        let factor = 1.0 - exp(-dt * 18.0)
        if let animatedRange { self.animatedRange = lerpRange(animatedRange, targetRange, factor) }

        for i in currentWeights.indices where i < targetWeights.count {
            currentWeights[i] += (targetWeights[i] - currentWeights[i]) * factor
        }
        currentLeftRange = lerpRange(currentLeftRange, targetLeftRange, factor)
        if let tr = targetRightRange {
            let cr = currentRightRange ?? tr
            currentRightRange = lerpRange(cr, tr, factor)
        } else {
            currentRightRange = nil
        }
        if effectiveType == .pie && currentPiePop.count == cachedPieSlices.count {
            for i in currentPiePop.indices {
                let target = i == hoveredPieSlice ? 1.0 : 0.0
                currentPiePop[i] += (target - currentPiePop[i]) * factor
            }
        }

        if !needsAnimation() {
            snapAnimations()
        }
    }

    func markFrameTime(_ now: Double) {
        lastFrameTime = now
    }

    func markRendered() {
        hasRenderedOnce = true
        if axisScaleHeight != plotRect().height { syncTargets(animate: false) }
    }

    func lerpRange(_ a: ClosedRange<Double>, _ b: ClosedRange<Double>, _ t: Double) -> ClosedRange<Double> {
        let lo = a.lowerBound + (b.lowerBound - a.lowerBound) * t
        let hi = a.upperBound + (b.upperBound - a.upperBound) * t
        return lo...max(lo + 1e-9, hi)
    }

    func plotInput(scale: CGFloat) -> ChartPlotInput? {
        let type = effectiveType
        let pr = plotRect()
        guard !data.isEmpty, pr.width > 1, pr.height > 1, type != .pie else { return nil }
        return ChartPlotInput(
            data: data, type: type, size: pr.size, scale: max(1, scale), range: viewport.range,
            left: viewport.left, right: viewport.right, weights: currentWeights,
            hoveredIndex: (type == .bars || type == .stackedBars) ? hoveredIndex : nil
        )
    }

    func refreshPieSlices() {
        cachedPieSlices = ChartMath.pieSlices(
            data: pieZoom?.data ?? data,
            visible: visibleMask,
            weights: currentWeights,
            range: effectiveRange,
            selectedIndex: pieZoom?.selectedIndex
        )
        if currentPiePop.count != cachedPieSlices.count {
            currentPiePop = cachedPieSlices.indices.map { $0 == hoveredPieSlice ? 1.0 : 0.0 }
        }
    }

    func headerTitle() -> String {
        if !options.title.isEmpty { return options.title }
        if let zoom = pieZoom {
            return ChartMath.formatDayTitle(zoom.data.x[zoom.selectedIndex])
        }
        return ChartMath.formatRangeTitle(
            x: data.x,
            range: viewport.range,
            xFormat: options.xFormat,
            stepInterval: data.stepInterval,
            type: effectiveType,
            dualAxis: options.dualAxis
        )
    }

    func axisLayout(scale: CGFloat, leftTickSizes: [CGSize], rightTickSizes: [CGSize], xTickSizes: [Int: CGSize]) -> ChartLayerAxisFrames {
        let pr = plotRect()
        let type = effectiveType
        let pixel = 1 / max(1, scale)
        let usesBarGrid = type == .bars || type == .stackedBars || type == .percent || (type == .step && !options.dualAxis)
        let useRightGrid = options.dualAxis && !(visibleMask.first ?? true)
        let ticks = useRightGrid ? rightTicks : leftTicks
        let range = useRightGrid ? currentRightRange ?? currentLeftRange : currentLeftRange
        let span = max(1e-9, range.upperBound - range.lowerBound)
        var gridFrames: [CGRect] = []
        for tick in ticks {
            let y = ceil((pr.maxY - CGFloat((tick.value - range.lowerBound) / span) * pr.height) * max(1, scale)) / max(1, scale)
            guard y < pr.maxY - 2, y >= pr.minY - pixel else { continue }
            gridFrames.append(CGRect(x: pr.minX, y: y - pixel / 2, width: pr.width, height: pixel))
        }
        let baseline = CGRect(x: pr.minX, y: pr.maxY - pixel / 2, width: pr.width, height: pixel)
        func tickFrames(_ ticks: [ChartYTick], range: ClosedRange<Double>, sizes: [CGSize], rightAligned: Bool) -> [CGRect] {
            let span = max(1e-9, range.upperBound - range.lowerBound)
            var frames: [CGRect] = []
            for (index, tick) in ticks.enumerated() {
                let y = pr.maxY - CGFloat((tick.value - range.lowerBound) / span) * pr.height
                let size = index < sizes.count ? sizes[index] : .zero
                guard y >= pr.minY, y <= pr.maxY, size.width > 0 else {
                    frames.append(.zero)
                    continue
                }
                let x = rightAligned ? pr.maxX - size.width : pr.minX
                frames.append(CGRect(x: x, y: y - 19, width: size.width, height: size.height))
            }
            return frames
        }
        var xTickIndices: [Int] = []
        let format = ChartMath.resolvedXFormat(options.xFormat, x: data.x, stepInterval: data.stepInterval)
        ChartMath.horizontalTickIndices(
            x: data.x, plotWidth: pr.width, sideInset: pr.minX, format: format,
            stepInterval: data.stepInterval, range: viewport.range, type: type, into: &xTickIndices
        )
        let xSpan = max(1e-9, data.xMax - plotXMin)
        let visLo = plotXMin + viewport.range.lowerBound * xSpan
        let visHi = plotXMin + viewport.range.upperBound * xSpan
        let visSpan = max(1e-9, visHi - visLo)
        var xTickFrames: [CGRect] = []
        for index in xTickIndices {
            guard data.x.indices.contains(index), let size = xTickSizes[index] else { continue }
            let value = data.x[index]
            let cx = pr.minX + CGFloat((value - visLo) / visSpan) * pr.width
            xTickFrames.append(CGRect(x: cx - size.width + 1, y: pr.maxY + 6, width: size.width, height: size.height))
        }
        return ChartLayerAxisFrames(
            plotRect: pr,
            gridFrames: gridFrames,
            baseline: baseline,
            leftTickFrames: tickFrames(leftTicks, range: currentLeftRange, sizes: leftTickSizes, rightAligned: false),
            rightTickFrames: tickFrames(rightTicks, range: currentRightRange ?? currentLeftRange, sizes: rightTickSizes, rightAligned: true),
            xTickFrames: xTickFrames,
            usesBarGrid: usesBarGrid
        )
    }

    func tooltipContent(index: Int, pieSum: Double = 0) -> ChartTooltipContent? {
        let type = effectiveType
        var header = ""
        var rows: [ChartTooltipRow] = []
        if type == .pie {
            guard data.series.indices.contains(index) else { return nil }
            let s = data.series[index]
            rows.append(ChartTooltipRow(prefix: "", label: s.name, value: ChartMath.formatDetailNumber(pieSum), currencyIcon: "", seriesIndex: index))
        } else if index >= 0 && index < data.count {
            if type == .step && !options.dualAxis, let timestamp = Int(exactly: data.x[index].rounded(.towardZero)) {
                header = "\(timestamp):00"
            } else {
                header = ChartMath.formatDetailDate(data.x[index], zoomed: isEffectivelyZoomed)
            }
            if !options.currency.isEmpty && !data.series.isEmpty {
                let raw = data.series[0].values[index]
                let revTitle = options.currency == "TON" ? options.strings.revenueTon : options.strings.revenueXtr
                rows.append(ChartTooltipRow(
                    prefix: "", label: revTitle,
                    value: ChartMath.formatCurrencyDetail(raw, currency: options.currency),
                    currencyIcon: options.currency, seriesIndex: 0
                ))
                if options.rate > 0 {
                    rows.append(ChartTooltipRow(
                        prefix: "", label: options.strings.revenueUsd,
                        value: ChartMath.formatUsd(raw, currency: options.currency, rate: options.rate),
                        currencyIcon: "", seriesIndex: nil
                    ))
                }
            } else {
                var sum = 0.0
                var visCount = 0
                for (si, s) in data.series.enumerated() where si < visibleMask.count && visibleMask[si] {
                    sum += max(0, s.values[index])
                    visCount += 1
                }
                for (si, s) in data.series.enumerated() where si < visibleMask.count && visibleMask[si] {
                    let v = s.values[index]
                    let pctPrefix: String
                    if type == .percent && sum > 0 {
                        pctPrefix = "\(Int((max(0, v) / sum * 100).rounded()))%"
                    } else {
                        pctPrefix = ""
                    }
                    rows.append(ChartTooltipRow(
                        prefix: pctPrefix, label: s.name, value: ChartMath.formatDetailNumber(v),
                        currencyIcon: "", seriesIndex: si
                    ))
                }
                if type == .stackedBars && visCount > 1 {
                    rows.append(ChartTooltipRow(
                        prefix: "", label: options.strings.total, value: ChartMath.formatDetailNumber(sum),
                        currencyIcon: "", seriesIndex: nil
                    ))
                }
            }
        }
        guard !rows.isEmpty else { return nil }
        return ChartTooltipContent(
            header: header,
            rows: rows,
            showChevron: (options.zoomable || (type == .percent && options.zoomToPie)) && !isEffectivelyZoomed
        )
    }

    func tooltipSize(_ content: ChartTooltipContent) -> CGSize {
        let isGlass = options.style.isGlass
        let padH: CGFloat = isGlass ? 14 : 10
        let padV: CGFloat = isGlass ? 10 : 8
        let inset: CGFloat = 2
        let rowH: CGFloat = 18
        let headerH: CGFloat = content.header.isEmpty && !content.showChevron ? 0 : rowH
        let prefixW: CGFloat = effectiveType == .percent ? 45 : 0
        func valueWidth(_ text: String) -> CGFloat {
            ChartTextCache.measureWidth(text, size: 12, weight: .bold)
        }
        let valueColumn = content.rows.map { valueWidth($0.value) + ($0.currencyIcon.isEmpty ? 0 : 11) }.max() ?? 0
        let labelColumn = content.rows.map { ChartTextCache.measureWidth($0.label, size: 12, weight: .regular) }.max() ?? 0
        let width = ceil(2 * (padH + inset) + prefixW + max(60, labelColumn, valueWidth(content.header)) + valueColumn)
        let height = ceil(padV * 2 + headerH + CGFloat(content.rows.count) * rowH)
        return CGSize(width: width, height: height)
    }

    func hoverLineX(index: Int) -> CGFloat? {
        let pr = plotRect()
        guard data.x.indices.contains(index) else { return nil }
        let span = max(1e-9, data.xMax - plotXMin)
        let visLo = plotXMin + viewport.range.lowerBound * span
        let visHi = plotXMin + viewport.range.upperBound * span
        let visSpan = max(1e-9, visHi - visLo)
        let stepOffset = (effectiveType == .step && options.dualAxis) ? data.stepInterval * 0.5 : 0
        let xVal = data.x[index] - stepOffset
        return CGFloat((xVal - visLo) / visSpan) * pr.width
    }
}
