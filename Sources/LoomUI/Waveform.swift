import LoomPlatform
import LoomCore

final class WaveformLayer: LoomLayer {
    struct Metrics: Equatable {
        var bar: CGFloat = 2
        var gap: CGFloat = 1
        var minHeight: CGFloat = 2
        var maxHeight: CGFloat = 11
        var radius: CGFloat = 1

        init() {}

        init(_ v: Value) {
            guard case let .record(r) = v else { return }
            if let x = r["width"]?.asDouble { bar = max(0.5, CGFloat(x)) }
            if let x = r["gap"]?.asDouble { gap = max(0, CGFloat(x)) }
            if let x = r["min"]?.asDouble { minHeight = max(0, CGFloat(x)) }
            if let x = r["max"]?.asDouble { maxHeight = max(0, CGFloat(x)) }
            if let x = r["radius"]?.asDouble { radius = max(0, CGFloat(x)) }
        }
    }

    struct Drawing: Equatable {
        var peaks: [CGFloat] = []
        var metrics = Metrics()
        var outside: LoomCGColor?
        var unplayed: LoomCGColor?
        var played: LoomCGColor?
        var trim: Range<CGFloat> = 0 ..< 0
        var progress: CGFloat = 0
        var size: CGSize = .zero
    }

    private(set) var drawing = Drawing()
    private var peaksSource: Value = .null
    private(set) var draws = 0
    private let playedClip = LoomCALayer()
    private let playedContent = WaveformPlayedLayer()
    private var playedDirty = true
    private var paths: (outside: LoomCGPath, inside: LoomCGPath)?

    override func commonInit() {
        super.commonInit()
        needsDisplayOnBoundsChange = true
        playedClip.masksToBounds = true
        playedClip.anchorPoint = .zero
        playedContent.anchorPoint = .zero
        playedClip.addSublayer(playedContent)
        addSublayer(playedClip)
    }

    func reset() {
        drawing = Drawing()
        peaksSource = .null
        contents = nil
        paths = nil
        playedDirty = true
        playedContent.contents = nil
        playedContent.inside = nil
        playedClip.isHidden = true
    }

    var playedWidth: CGFloat {
        max(0, min(drawing.progress, drawing.trim.upperBound) - drawing.trim.lowerBound)
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        var next = drawing
        if s.peaks != peaksSource {
            peaksSource = s.peaks
            next.peaks = (s.peaks.asList ?? []).map { CGFloat(max(0, min(1, $0.asDouble ?? 0))) }
        }
        next.metrics = Metrics(s.bars)
        next.unplayed = theme.color(s.foreground, default: "accent")
        next.outside = theme.colorOrNil(s.offTint) ?? next.unplayed
        next.played = theme.colorOrNil(s.tint) ?? next.unplayed
        let from = CGFloat(s.minValue)
        if s.maxValue > s.minValue {
            next.trim = from ..< CGFloat(s.maxValue)
        } else {
            next.trim = s.minValue == 0 && s.maxValue == 0 ? 0 ..< .greatestFiniteMagnitude : from ..< from
        }
        next.progress = CGFloat(s.progress ?? 0)
        next.size = bounds.size
        apply(next)
    }

    private func apply(_ next: Drawing) {
        var base = next
        base.progress = 0
        var current = drawing
        current.progress = 0
        let redraw = base != current
        drawing = next
        if redraw {
            paths = nil
            setNeedsDisplay()
            playedDirty = true
        }
        layoutPlayed()
    }

    private func layoutPlayed() {
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        let width = playedWidth
        playedClip.isHidden = width <= 0
        if width > 0, playedDirty {
            playedDirty = false
            playedContent.drawing = drawing
            playedContent.inside = currentPaths().inside
            playedContent.contentsScale = contentsScale
            playedContent.setNeedsDisplay()
        }
        let lo = drawing.trim.lowerBound.isFinite ? drawing.trim.lowerBound : 0
        playedClip.frame = CGRect(x: lo, y: 0, width: width, height: bounds.height)
        playedContent.frame = CGRect(x: -lo, y: 0, width: bounds.width, height: bounds.height)
        LoomCATransaction.commit()
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        if drawing.size != bounds.size {
            var next = drawing
            next.size = bounds.size
            apply(next)
        }
    }

    static func bars(_ d: Drawing, height: CGFloat, width: CGFloat) -> (outside: LoomCGPath, inside: LoomCGPath) {
        let m = d.metrics
        let step = m.bar + m.gap
        let outside = LoomCGMutablePath()
        let inside = LoomCGMutablePath()
        guard step > 0, width > 0 else { return (outside, inside) }
        let count = min(d.peaks.count, Int(floor((width + m.gap) / step)))
        for i in 0 ..< max(0, count) {
            let x = CGFloat(i) * step
            let h = min(m.maxHeight, max(m.minHeight, d.peaks[i] * m.maxHeight))
            let radius = min(m.radius, m.bar / 2, h / 2)
            let rect = CGRect(x: x, y: (height - h) / 2, width: m.bar, height: h)
            let path = d.trim.contains(x + m.bar / 2) ? inside : outside
            path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
        }
        return (outside, inside)
    }

    static func fill(_ ctx: LoomCGContext, _ path: LoomCGPath, _ color: LoomCGColor?) {
        guard let color, !path.isEmpty else { return }
        ctx.setFillColor(color)
        ctx.addPath(path)
        ctx.fillPath()
    }

    private func currentPaths() -> (outside: LoomCGPath, inside: LoomCGPath) {
        if let paths { return paths }
        let built = WaveformLayer.bars(drawing, height: bounds.height, width: bounds.width)
        paths = built
        return built
    }

    override func draw(in ctx: LoomCGContext) {
        let d = drawing
        guard !d.peaks.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        draws += 1
        let paths = currentPaths()
        WaveformLayer.fill(ctx, paths.outside, d.outside)
        WaveformLayer.fill(ctx, paths.inside, d.unplayed)
    }
}

final class WaveformPlayedLayer: LoomCALayer {
    var drawing = WaveformLayer.Drawing()
    var inside: LoomCGPath?

    override init() {
        super.init()
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func action(forKey event: String) -> LoomCAAction? {
        NSNull()
    }

    override func draw(in ctx: LoomCGContext) {
        guard let inside, bounds.width > 0, bounds.height > 0 else { return }
        WaveformLayer.fill(ctx, inside, drawing.played)
    }
}
