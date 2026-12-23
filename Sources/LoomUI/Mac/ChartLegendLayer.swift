import AppKit
import LoomCore

final class ChartLegendLayer: LoomLayer, ChartLegendDisplaying {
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

        guard series.count > 1, bounds.width > 1 else {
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
            chip.isHidden = false
            chip.frame = frame
            chip.cornerRadius = isGlass ? frame.height * 0.5 : 6
            chip.borderWidth = isGlass || !active ? 1 : 0
            chip.borderColor = isGlass
                ? (active ? LoomTheme.rgb(0xFFFFFF, palette.isDark ? 0.22 : 0.38) : color.copy(alpha: 0.55))
                : color
            chip.backgroundColor = active ? color : nil
            chip.sheen.isHidden = !(active && isGlass)
            chip.sheen.frame = chip.bounds.insetBy(dx: 1, dy: 1)
            chip.sheen.cornerRadius = (frame.height - 2) / 2
            chip.sheen.masksToBounds = true

            let textColor = active ? LoomTheme.rgb(0xFFFFFF) : color
            let fitted = ChartLegendLayout.fittedTitle(s.name, width: bounds.width, measureTextWidth: Self.measureTitle)
            let title = active ? "✓ " + fitted : fitted
            if let img = ChartTextCache.label(title, size: 14, weight: .medium, color: textColor, scale: scale, space: rasterSpace) {
                chip.label.contents = img.image
                chip.label.contentsScale = scale
                let lx = floor((frame.width - img.size.width) * 0.5)
                let ly = floor((frame.height - img.size.height) * 0.5)
                chip.label.frame = CGRect(x: lx, y: ly, width: img.size.width, height: img.size.height)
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
        anim.values = [0, -5, 5, -3.5, 3.5, -1.5, 0]
        anim.duration = 0.28
        chips[index].add(anim, forKey: "chartLegendShake")
    }
}
