import AppKit
import LoomCore

final class ChartPreviewLayer: LoomLayer {
    private let dataCache = ChartDataCache()
    weak var chartRenderer: Renderer?
    private(set) var data: ChartData = .empty
    private(set) var chartType: ChartType = .line
    private(set) var options = ChartOptions()
    private var theme: LoomTheme = .light
    private var palette = ChartPalette(theme: .light)
    private(set) var range: ClosedRange<Double> = 0.0...1.0
    private var visibleMask: [Bool] = []
    private var interactiveVisibleOverride: [String]?
    private var selection = ChartRangeSelection()
    private var configuredRange: Value = .null
    private var pieData: ChartData?
    var isPieZoomed: Bool { pieData != nil }
    private var isPaged: Bool { isPieZoomed || options.paged }
    private var dragMode: ChartPreviewInteraction.Drag?

    private let clipLayer = CALayer()
    private let miniPlotLayer = CALayer()
    private let leftTintLayer = CALayer()
    private let rightTintLayer = CALayer()
    private let frameLayer = CALayer()
    private let leftHandleLayer = CALayer()
    private let rightHandleLayer = CALayer()

    private var lastMiniKey: ChartPreviewPlotKey<CGColorSpace>?
    private var lastHandleKey: HandleKey?
    private(set) var miniRedraws = 0

    private struct HandleKey: Equatable {
        let size: CGSize
        let style: ChartVisualStyle
        let theme: Int
        let scale: CGFloat
        let space: CGColorSpace
    }

    override func commonInit() {
        super.commonInit()
        delegate = LoomActionlessDelegate.shared
        for l in [clipLayer, miniPlotLayer, leftTintLayer, rightTintLayer, frameLayer, leftHandleLayer, rightHandleLayer] as [CALayer] {
            l.delegate = LoomActionlessDelegate.shared
        }
        clipLayer.masksToBounds = true
        clipLayer.cornerRadius = 9
        frameLayer.cornerRadius = 9
        frameLayer.borderWidth = 1.5
        addSublayer(clipLayer)
        clipLayer.addSublayer(miniPlotLayer)
        clipLayer.addSublayer(leftTintLayer)
        clipLayer.addSublayer(rightTintLayer)
        addSublayer(frameLayer)
        frameLayer.addSublayer(leftHandleLayer)
        frameLayer.addSublayer(rightHandleLayer)
    }

    func reset() {
        dataCache.clear()
        data = .empty
        chartType = .line
        options = ChartOptions()
        range = 0.0...1.0
        visibleMask = []
        interactiveVisibleOverride = nil
        selection = ChartRangeSelection()
        configuredRange = .null
        pieData = nil
        dragMode = nil
        lastMiniKey = nil
        lastHandleKey = nil
        miniRedraws = 0
        miniPlotLayer.contents = nil
        leftHandleLayer.contents = nil
        rightHandleLayer.contents = nil
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        self.theme = theme
        self.palette = ChartPalette(theme: theme)
        let prevData = data
        let nextData = chartRenderer?.resolveChartData(dataCache, x: s.axisX, series: s.series)
            ?? dataCache.resolve(x: s.axisX, series: s.series)
        let nextType = ChartType.parse(s.chartType)
        let nextOptions = ChartOptions.parse(s.chartOptions)
        let changedData = nextData != prevData || nextType != chartType
        if changedData {
            lastMiniKey = nil
            pieData = nil
            dragMode = nil
        }
        if nextData.series.map(\.id) != prevData.series.map(\.id) {
            interactiveVisibleOverride = nil
        }
        self.data = nextData
        self.chartType = nextType
        self.options = nextOptions
        configuredRange = s.chartRange
        selection.configure(ChartRange.parse(configuredRange, minRange: options.minRange), zoomed: options.zoomed, changedData: changedData)
        if !isPieZoomed {
            range = selection.range
        }
        if let overrideIds = interactiveVisibleOverride, s.chartVisible == .null {
            self.visibleMask = ChartVisibility.parse(.list(overrideIds.map { .string($0) }), series: nextData.series)
        } else {
            self.visibleMask = ChartVisibility.parse(s.chartVisible, series: nextData.series)
        }
        autoreleasepool { renderNow() }
    }

    func updateRange(_ value: Value) {
        guard value != configuredRange else { return }
        configuredRange = value
        selection.configure(ChartRange.parse(value, minRange: options.minRange), zoomed: options.zoomed, changedData: false)
        guard !isPieZoomed, range != selection.range else { return }
        range = selection.range
        layoutSelectionChrome()
    }

    func applyInteractiveVisible(_ ids: [String]) {
        interactiveVisibleOverride = ids
        visibleMask = ChartVisibility.parse(.list(ids.map { .string($0) }), series: data.series)
        renderNow()
    }

    func beginPieZoom(data: ChartData, range: ClosedRange<Double>) {
        pieData = data
        self.range = range
        lastMiniKey = nil
        renderNow()
    }

    func endPieZoom() {
        pieData = nil
        range = selection.range
        lastMiniKey = nil
        renderNow()
    }

    func setInteractiveRange(_ range: ClosedRange<Double>) {
        self.range = range
        if !isPieZoomed { selection.select(range) }
        layoutSelectionChrome()
    }

    func selectAdjacentPage(_ offset: Int) -> ClosedRange<Double>? {
        guard let pieData, let next = ChartPreviewInteraction.adjacentPage(of: range, offset: offset, count: pieData.count) else { return nil }
        setInteractiveRange(next)
        return next
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if bounds.width > 0 && bounds.height > 0 {
            renderNow()
        }
    }

    private func previewRect() -> CGRect {
        ChartPreviewLayout.previewRect(in: bounds)
    }

    private func renderNow() {
        guard bounds.width > 1 && bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let pr = previewRect()
        clipLayer.frame = pr
        clipLayer.cornerRadius = ChartPreviewLayout.cornerRadius(style: options.style)
        frameLayer.cornerRadius = clipLayer.cornerRadius
        renderMiniPlot(rect: pr)
        updateChromeStyle()
        layoutSelectionChrome()
    }

    private func renderMiniPlot(rect pr: CGRect) {
        switch ChartPreviewPlotStep(replacing: &lastMiniKey, data: pieData ?? data, type: chartType, options: options, visibleMask: visibleMask,
                                    isPieZoomed: isPieZoomed, size: pr.size, scale: max(1, contentsScale), space: rasterSpace, themeIdentity: theme.identity) {
        case .keep:
            break
        case .clear:
            miniPlotLayer.contents = nil
        case let .draw(input):
            miniRedraws += 1
            let colors = input.data.series.enumerated().map { palette.seriesColor($0.element, index: $0.offset, theme: theme) }
            miniPlotLayer.frame = CGRect(origin: .zero, size: input.size)
            miniPlotLayer.contentsScale = input.scale
            miniPlotLayer.contents = ChartPlotGeometry().preview(input, colors: colors, space: rasterSpace)
        }
    }

    private func updateChromeStyle() {
        let isGlass = options.style.isGlass
        let tint = isGlass ? palette.previewTint.copy(alpha: ChartPreviewChrome.glassTintAlpha) : palette.previewTint
        leftTintLayer.backgroundColor = tint
        rightTintLayer.backgroundColor = tint
        leftTintLayer.cornerRadius = clipLayer.cornerRadius
        rightTintLayer.cornerRadius = clipLayer.cornerRadius
        frameLayer.borderColor = palette.previewFrame
    }

    private func updateHandleImage(size: CGSize) {
        let scale = max(1, contentsScale)
        let key = HandleKey(size: size, style: options.style, theme: theme.identity, scale: scale, space: rasterSpace)
        guard key != lastHandleKey else { return }
        lastHandleKey = key

        let padding = ChartPreviewLayout.handlePadding
        let bitmapSize = ChartPreviewChrome.handleBitmapSize(handleSize: size, padding: padding, scale: scale)
        let width = bitmapSize.pixelWidth
        let height = bitmapSize.pixelHeight
        guard let bitmap = LoomBitmap(width: width, height: height, space: rasterSpace) else { return }
        let context = bitmap.context
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)

        let isGlass = options.style.isGlass
        let appearance = ChartPreviewChrome.handleAppearance(isGlass: isGlass, isDark: palette.isDark)
        let canvas = CALayer()
        canvas.frame = CGRect(x: 0, y: 0, width: bitmapSize.logicalWidth, height: bitmapSize.logicalHeight)
        let shape = CALayer()
        shape.frame = CGRect(origin: CGPoint(x: padding, y: padding), size: size)
        shape.contentsScale = scale
        shape.cornerRadius = appearance.cornerRadius
        shape.backgroundColor = isGlass ? palette.previewHandle : LoomTheme.rgb(0xFFFFFF)
        shape.borderColor = appearance.usesLightBorder ? LoomTheme.rgb(0xFFFFFF, appearance.borderAlpha) : LoomTheme.rgb(0x000000, appearance.borderAlpha)
        shape.borderWidth = appearance.borderWidth
        shape.shadowColor = LoomTheme.rgb(0x000000)
        shape.shadowOffset = CGSize(width: 0, height: ChartPreviewChrome.shadowOffsetY)
        shape.shadowRadius = ChartPreviewChrome.shadowRadius
        shape.shadowOpacity = appearance.shadowOpacity
        canvas.addSublayer(shape)
        canvas.render(in: context)

        let image = bitmap.makeImage()
        for handle in [leftHandleLayer, rightHandleLayer] {
            handle.contents = image
            handle.contentsScale = scale
        }
    }

    private func layoutSelectionChrome() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let chrome = ChartPreviewLayout.selectionChrome(in: previewRect(), range: range, style: options.style)
        leftTintLayer.frame = chrome.leftTintFrame
        rightTintLayer.frame = chrome.rightTintFrame
        frameLayer.frame = chrome.frameRect
        updateHandleImage(size: chrome.handleSize)
        leftHandleLayer.frame = chrome.leftHandleFrame
        rightHandleLayer.frame = chrome.rightHandleFrame
    }

    func beginDrag(at point: CGPoint, clickCount: Int) -> ClosedRange<Double>? {
        guard let start = ChartPreviewInteraction.begin(at: point.x, in: previewRect(), range: range, clicks: clickCount, paged: isPaged, pageCount: pieData?.count) else { return nil }
        dragMode = start.drag
        if let next = start.range { setInteractiveRange(next) }
        return start.range
    }

    func continueDrag(to point: CGPoint) -> ClosedRange<Double>? {
        guard let dragMode, let next = ChartPreviewInteraction.continueDrag(dragMode, to: point.x, in: previewRect(), range: range, minRange: options.minRange, pageCount: pieData?.count) else { return nil }
        setInteractiveRange(next)
        return next
    }

    func endDrag() {
        dragMode = nil
    }

    func cursor(at point: CGPoint) -> NSCursor? {
        let pr = previewRect()
        guard pr.contains(point) else { return nil }
        switch ChartPreviewInteraction.hit(at: point.x, in: pr, range: range, paged: isPaged) {
        case .lowerHandle, .upperHandle: return .resizeLeftRight
        case .pan: return .openHand
        case .recenter: return .pointingHand
        }
    }
}
