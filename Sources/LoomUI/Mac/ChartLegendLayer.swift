import AppKit
import LoomCore

final class ChartLegendLayer: LoomLayer, ChartLegendDisplaying, ChartSiblingLegend {
    private final class ChipLayer: CALayer {
        let sheen = CAGradientLayer()
        let label = CALayer()

        override init() {
            super.init()
            delegate = LoomActionlessDelegate.shared
            for l in [sheen, label] as [CALayer] { l.delegate = LoomActionlessDelegate.shared }
            masksToBounds = true
            sheen.startPoint = CGPoint(x: 0.5, y: 0)
            sheen.endPoint = CGPoint(x: 0.5, y: 1)
            sheen.colors = [LoomTheme.rgb(0xFFFFFF, 0.24), LoomTheme.rgb(0xFFFFFF, 0.0)]
            sheen.locations = [0, 0.6]
            addSublayer(sheen)
            addSublayer(label)
        }

        override init(layer: Any) {
            super.init(layer: layer)
        }

        required init?(coder: NSCoder) { nil }
    }

    private let state = ChartLegendState()
    var series: [ChartSeries] { state.series }
    var visibleMask: [Bool] { state.visibleMask }
    private var options: ChartOptions { state.options }
    private var theme: LoomTheme = .light
    private var palette = ChartPalette(theme: .light)
    private var chips: [ChipLayer] = []
    private(set) var chipFrames: [CGRect] = []

    override func commonInit() {
        super.commonInit()
        delegate = LoomActionlessDelegate.shared
    }

    func reset() {
        state.reset()
        chipFrames = []
        for c in chips { c.removeFromSuperlayer() }
        chips.removeAll()
    }

    static func measure(_ element: Element, maxWidth: CGFloat) -> CGSize {
        ChartLegendState.measure(series: element.style.series, maxWidth: maxWidth, textWidth: measureTitle)
    }

    static func measureChart(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        ChartLegendState.measureChart(options: element.style.chartOptions, maxWidth: maxWidth, textWidth: measureTitle)
    }

    private static func measureTitle(_ title: String) -> CGFloat {
        ChartTextCache.measureWidth(title, size: 14, weight: .medium)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        self.theme = theme
        self.palette = ChartPalette(theme: theme)
        state.configure(series: s.series, visible: s.chartVisible, options: s.chartOptions)
        autoreleasepool { renderLegend() }
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if bounds.width > 0 {
            renderLegend()
        }
    }

    func renderLegend() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard ChartLegendChipLayout.shouldRender(seriesCount: series.count, width: bounds.width) else {
            chipFrames = []
            for c in chips { c.isHidden = true }
            return
        }

        let titles = series.map(\.name)
        let layout = ChartLegendLayout.frames(width: bounds.width, titles: titles, measureTextWidth: Self.measureTitle)
        chipFrames = layout.frames
        while chips.count < series.count {
            let c = ChipLayer()
            addSublayer(c)
            chips.append(c)
        }
        for i in series.count..<chips.count { chips[i].isHidden = true }

        let scale = max(1, contentsScale)
        let isGlass = options.style.isGlass
        for (i, s) in series.enumerated() {
            let chip = chips[i]
            let frame = layout.frames[i]
            let active = i < visibleMask.count ? visibleMask[i] : true
            let color = palette.seriesColor(s, index: i, theme: theme)
            let style = ChartLegendChipLayout.chipStyle(width: frame.width, height: frame.height, isGlass: isGlass, active: active)
            let borderAlpha = ChartLegendChipLayout.glassActiveBorderAlpha(isDark: palette.isDark)
            chip.isHidden = false
            chip.frame = frame
            chip.cornerRadius = style.cornerRadius
            chip.borderWidth = style.borderWidth
            chip.borderColor = isGlass
                ? (active ? LoomTheme.rgb(0xFFFFFF, borderAlpha) : color.copy(alpha: ChartLegendChipLayout.inactiveGlassBorderAlpha))
                : color
            chip.backgroundColor = active ? color : nil
            chip.sheen.isHidden = !style.showsSheen
            chip.sheen.frame = CGRect(x: style.sheenFrame.origin.x, y: style.sheenFrame.origin.y, width: style.sheenFrame.width, height: style.sheenFrame.height)
            chip.sheen.cornerRadius = style.sheenCornerRadius
            chip.sheen.masksToBounds = true

            let textColor = active ? LoomTheme.rgb(0xFFFFFF) : color
            let fitted = ChartLegendLayout.fittedTitle(s.name, width: bounds.width, measureTextWidth: Self.measureTitle)
            let title = ChartLegendChipLayout.displayTitle(fitted, active: active)
            if let img = ChartTextCache.label(title, size: ChartLegendChipLayout.fontSize, weight: .medium, color: textColor, scale: scale, space: rasterSpace) {
                chip.label.contents = img.image
                chip.label.contentsScale = scale
                let labelRect = ChartLegendChipLayout.labelFrame(chipWidth: frame.width, chipHeight: frame.height, labelWidth: img.size.width, labelHeight: img.size.height)
                chip.label.frame = CGRect(x: labelRect.origin.x, y: labelRect.origin.y, width: labelRect.width, height: labelRect.height)
            }
        }
    }

    func hitChip(at point: CGPoint) -> Int? {
        ChartLegendLayout.hit(at: point, frames: chipFrames)
    }

    func toggle(index: Int) -> [String]? { state.change(index, solo: false, display: self) }
    func solo(index: Int) -> [String]? { state.change(index, solo: true, display: self) }

    func shakeChip(at index: Int) {
        guard index >= 0 && index < chips.count else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
        anim.values = ChartLegendChipLayout.shakeValues
        anim.duration = ChartLegendChipLayout.shakeDuration
        chips[index].add(anim, forKey: ChartLegendChipLayout.shakeKey)
    }
}
