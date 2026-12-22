import AppKit
import LoomCore
import LoomNavigation

struct LoomStepOption: Equatable {
    let title: String
    let image: String
    let label: String

    static func read(_ steps: Value) -> (options: [LoomStepOption], titled: Bool) {
        var titled = false
        let options: [LoomStepOption] = (steps.asList ?? []).map { step in
            if case let .record(fields) = step {
                if fields["title"] != nil { titled = true }
                let title = fields["title"]?.text ?? ""
                return LoomStepOption(title: title, image: fields["image"]?.text ?? "", label: fields["label"]?.text ?? title)
            }
            titled = true
            return LoomStepOption(title: step.text, image: "", label: step.text)
        }
        return (options, titled)
    }

    static func markers(_ value: Value) -> [CGFloat] {
        guard let list = value.asList, list.count == 2, let low = list[0].asDouble, let high = list[1].asDouble else { return [] }
        return [CGFloat(low), CGFloat(high)]
    }
}

final class StepSliderBox {
    struct Key: Equatable {
        let titles: [String]
        let markers: [CGFloat]
    }

    let key: Key
    let titles: [TextBox]
    let markers: [TextBox]

    init(key: Key, titles: [TextBox], markers: [TextBox]) {
        self.key = key
        self.titles = titles
        self.markers = markers
    }
}

extension TextSystem {
    func stepSliderBox(_ e: Element) -> StepSliderBox {
        let read = LoomStepOption.read(e.style.steps)
        let key = StepSliderBox.Key(titles: read.titled ? read.options.map(\.title) : [], markers: LoomStepOption.markers(e.style.markers))
        if let b = e.textLayout as? StepSliderBox, b.key == key { return b }
        func text(_ string: String, size: CGFloat) -> TextBox {
            box(for: TextKey(text: string, font: FontSpec(size: size), lineLimit: 1, align: .start, strike: false, underline: false))
        }
        let b = StepSliderBox(key: key, titles: key.titles.map { text($0, size: 12) }, markers: key.markers.map { text("A", size: $0) })
        e.textLayout = b
        return b
    }
}

struct LoomStepSliderGeometry: Equatable {
    static let thumbSize = CGSize(width: 32, height: 20)
    static let liftedThumbSize = CGSize(width: 46, height: 28)
    static let square: CGFloat = 10

    let size: CGSize
    let count: Int
    let leading: CGFloat
    let trailing: CGFloat
    let top: CGFloat
    let shift: CGFloat
    let markerWidths: [CGFloat]
    let minX: CGFloat
    let lineWidth: CGFloat
    let per: CGFloat

    init(size: CGSize, count: Int, insets: Insets, titled: Bool, markerWidths: [CGFloat], scale: CGFloat) {
        self.size = size
        self.count = count
        leading = insets.leading
        trailing = insets.trailing
        top = insets.top
        shift = titled ? 24 - insets.bottom : 0
        self.markerWidths = markerWidths
        let minWidth = markerWidths.first ?? 0
        let maxWidth = markerWidths.count > 1 ? markerWidths[1] : 0
        let gap: CGFloat = markerWidths.isEmpty ? 0 : 20
        lineWidth = size.width - (insets.leading + minWidth) - (insets.trailing + maxWidth) - gap * 2
        minX = insets.leading + minWidth + gap
        let s = max(1, scale)
        per = (lineWidth / CGFloat(max(1, count - 1)) * s).rounded(.down) / s
    }

    func focusX(_ width: CGFloat) -> CGFloat { ((size.width - width) / 2).rounded() }
    func focusY(_ height: CGFloat) -> CGFloat { ((size.height - height) / 2).rounded() + shift }

    var lineY: CGFloat { focusY(2) }
    var lineEnd: CGFloat { focusX(lineWidth) + lineWidth }
    var squareY: CGFloat { focusY(Self.square) }
    var thumbCenterY: CGFloat { focusY(Self.thumbSize.height) + Self.thumbSize.height / 2 }

    func center(_ index: Int) -> CGFloat { minX + per * CGFloat(index) }

    static func index(of value: Double, count: Int) -> Int {
        guard value.isFinite, count > 0 else { return 0 }
        return Int(min(max(value.rounded(), 0), Double(count - 1)))
    }

    func centerX(at position: CGFloat) -> CGFloat {
        guard count > 0 else { return minX }
        let clamped = min(max(position, 0), CGFloat(count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, count - 1)
        return center(lower) + (center(upper) - center(lower)) * (clamped - CGFloat(lower))
    }

    func centerXUnclamped(at position: CGFloat) -> CGFloat { minX + per * position }

    func position(atX x: CGFloat) -> CGFloat {
        guard count > 1 else { return 0 }
        let step = max(1, per)
        return min(max((x - minX) / step, 0), CGFloat(count - 1))
    }

    func squareX(_ index: Int) -> CGFloat { center(index) - (index > 0 ? Self.square / 2 : 0) }

    func thumbRect(at position: CGFloat) -> CGRect {
        let s = Self.thumbSize
        return CGRect(x: centerX(at: position) - s.width / 2, y: thumbCenterY - s.height / 2, width: s.width, height: s.height)
    }

    func liftedRect(around rest: CGRect) -> CGRect {
        let s = Self.liftedThumbSize
        return CGRect(x: rest.midX - s.width / 2, y: rest.midY - s.height / 2, width: s.width, height: s.height)
    }

    var pressArea: CGRect {
        guard count > 0 else { return .null }
        let first = center(0), last = center(count - 1)
        return CGRect(x: first - 20, y: thumbCenterY - 16, width: last - first + 40, height: 32)
    }

    var stepRects: [CGRect] {
        let y = focusY(20)
        return (0..<count).map { CGRect(x: center($0) - 10, y: y, width: 20, height: 20) }
    }
}

enum LoomStepSliderMotion {
    static let settleDuration: CFTimeInterval = 0.35
    static let applyDelay: TimeInterval = 0.42
    static let commitHold: CFTimeInterval = 1
    static let lensDuration: TimeInterval = 0.4
    static let fadeDuration: CFTimeInterval = 0.2
    static let controlY: Double = 1 + 0.4 / 3
    static var timing: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.5, Float(controlY), 1, 1) }
    static var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func progress(_ t: Double) -> Double {
        let t = min(1, max(0, t))
        func bezier(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s
        }
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if bezier(mid, 0.5, 1) < t { low = mid } else { high = mid }
        }
        return bezier((low + high) / 2, controlY, 1)
    }
}

final class StepSliderLayer: LoomLayer {
    private struct Settle {
        let from: CGFloat
        let to: CGFloat
        let begin: CFTimeInterval
    }

    let accentLine = CALayer()
    let grayLine = CALayer()
    let thumb = CALayer()
    let lensHost = LoomLensLayers.plain()
    private(set) var lens: LoomLensLayers?
    private(set) var squares: [CALayer] = []
    private(set) var dots: [CALayer] = []
    private(set) var titleLayers: [CALayer] = []
    private(set) var imageLayers: [CALayer] = []
    private(set) var markerLayers: [CALayer] = []
    private(set) var geometry: LoomStepSliderGeometry?
    private(set) var current = 0
    private(set) var tracking = false
    private(set) var lifted = false
    private(set) var dragPosition: CGFloat?
    private(set) var committed: (value: Int, until: CFTimeInterval)?
    private(set) var pendingSelect: DispatchWorkItem?
    private var settle: Settle?
    private var hostCurrent = 0
    private var options: [LoomStepOption] = []
    private var titled = false
    private var insets = Insets()
    private var box: StepSliderBox?
    private var colors: (accent: CGColor, gray: CGColor, text: CGColor, card: CGColor, border: CGColor)?
    private var images: ((String) -> CGImage?)?
    private var rendered: (serial: [UInt64], colors: [CGColor], scale: CGFloat, images: [String])?
    private var configured = false
    private var mirrored = false
    private var textsMirrored = false
    var now: () -> CFTimeInterval = { CACurrentMediaTime() }
    var schedule: (TimeInterval, DispatchWorkItem) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }
    var lensEnabled: () -> Bool = { LoomControlLens.enabled() && LoomLensRuntime.shared != nil }

    override func commonInit() {
        super.commonInit()
        for l in [accentLine, grayLine, thumb] { l.delegate = LoomActionlessDelegate.shared }
        grayLine.anchorPoint = CGPoint(x: 1, y: 0)
        thumb.backgroundColor = LoomTheme.rgb(0xffffff)
        thumb.cornerRadius = LoomStepSliderGeometry.thumbSize.height / 2
        thumb.borderWidth = 0.5
        if #available(macOS 10.15, *) { thumb.cornerCurve = .continuous }
        thumb.zPosition = 1
        lensHost.zPosition = 2
        addSublayer(accentLine)
        addSublayer(grayLine)
        addSublayer(thumb)
        addSublayer(lensHost)
    }

    var targetPosition: CGFloat { dragPosition ?? CGFloat(current) }

    var renderedPosition: CGFloat {
        guard let settle else { return targetPosition }
        let t = (now() - settle.begin) / LoomStepSliderMotion.settleDuration
        if t >= 1 { return settle.to }
        return settle.from + (settle.to - settle.from) * CGFloat(LoomStepSliderMotion.progress(t))
    }

    var stepRects: [CGRect] { geometry?.stepRects ?? [] }

    func accessibilityValue() -> String? {
        options.indices.contains(current) ? options[current].label : nil
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let read = LoomStepOption.read(e.style.steps)
        let nextColors = (accent: theme.color(nil, default: "accent"), gray: theme.color(nil, default: "secondary"), text: theme.color(nil, default: "text"), card: theme.color(nil, default: "card"), border: theme.color(nil, default: "separator"))
        let nextBox = e.textLayout as? StepSliderBox
        let nextMirrored = e.style.flipsForRightToLeft
        let changed = read.options != options || read.titled != titled || insets != e.style.padding || box !== nextBox || !sameColors(nextColors) || nextMirrored != mirrored
        mirrored = nextMirrored
        options = read.options
        titled = read.titled
        insets = e.style.padding
        box = nextBox
        colors = nextColors
        images = theme.images
        if e.style.disabled {
            cancelTracking()
            cancelPendingSelection()
        }
        if !tracking {
            dragPosition = nil
            if lifted {
                lifted = false
                updateLens(from: nil, animation: .immediate)
            }
        }
        let index = LoomStepSliderGeometry.index(of: e.style.value, count: options.count)
        hostCurrent = index
        var next = index
        if let committed {
            if index == committed.value || now() > committed.until || committed.value >= options.count {
                self.committed = nil
            } else {
                next = committed.value
            }
        }
        let first = !configured
        configured = true
        if changed || next != current || first {
            current = next
            if !tracking { settle = nil }
            layoutContent()
        }
    }

    private func sameColors(_ c: (accent: CGColor, gray: CGColor, text: CGColor, card: CGColor, border: CGColor)) -> Bool {
        guard let colors else { return false }
        return colors.accent == c.accent && colors.gray == c.gray && colors.text == c.text && colors.card == c.card && colors.border == c.border
    }

    override func layoutContent() {
        guard let colors else { return }
        let markerWidths = (box?.markers ?? []).map { $0.size.width }
        let g = LoomStepSliderGeometry(size: bounds.size, count: options.count, insets: insets, titled: titled, markerWidths: markerWidths, scale: contentsScale)
        geometry = g
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lensHost.bounds = bounds
        lensHost.position = .zero
        lens?.layoutHost(lensHost.bounds)
        guard g.count > 0 else {
            for l in [accentLine, grayLine, thumb] { l.isHidden = true }
            sync(&squares, 0)
            sync(&dots, 0)
            sync(&titleLayers, 0)
            sync(&imageLayers, 0)
            sync(&markerLayers, 0)
            lens?.reset()
            CATransaction.commit()
            return
        }
        for l in [accentLine, grayLine, thumb] { l.isHidden = false }
        accentLine.backgroundColor = colors.accent
        accentLine.frame = CGRect(x: g.minX, y: g.lineY, width: max(0, g.lineWidth), height: 2)
        grayLine.backgroundColor = colors.gray
        grayLine.position = CGPoint(x: g.lineEnd, y: g.lineY)
        thumb.borderColor = colors.border
        sync(&squares, g.count)
        sync(&dots, g.count)
        for i in 0..<g.count {
            let x = g.squareX(i)
            squares[i].backgroundColor = colors.card
            squares[i].frame = CGRect(x: x, y: g.squareY, width: LoomStepSliderGeometry.square, height: LoomStepSliderGeometry.square)
            dots[i].frame = CGRect(x: x + LoomStepSliderGeometry.square / 2 - 2, y: g.squareY + 3, width: 4, height: 4)
            dots[i].cornerRadius = 2
        }
        layoutTexts(g, colors: colors)
        counterMirrorTexts()
        apply(position: renderedPosition, animatedFrom: nil)
        CATransaction.commit()
        updateLens(from: nil, animation: .immediate)
    }

    private func sync(_ layers: inout [CALayer], _ count: Int) {
        while layers.count > count { layers.removeLast().removeFromSuperlayer() }
        while layers.count < count {
            let l = LoomLensLayers.plain()
            l.contentsGravity = .center
            insertSublayer(l, below: thumb)
            layers.append(l)
        }
    }

    private func layoutTexts(_ g: LoomStepSliderGeometry, colors: (accent: CGColor, gray: CGColor, text: CGColor, card: CGColor, border: CGColor)) {
        let markers = box?.markers ?? []
        let titles = box?.titles ?? []
        let drawsTitles = titles.count == g.count && titles.count > 1
        let single = titles.count == 1 ? titles.first : nil
        let titleBoxes = drawsTitles ? titles : (single.map { [$0] } ?? [])
        let imageNames = drawsTitles ? options.map(\.image) : []
        let key = (serial: (markers + titleBoxes).map(\.serial), colors: [colors.text, colors.gray], scale: contentsScale, images: imageNames)
        let repaint = rendered.map { $0.serial != key.serial || $0.colors != key.colors || $0.scale != key.scale || $0.images != key.images } ?? true
        sync(&markerLayers, markers.count)
        sync(&titleLayers, titleBoxes.count)
        sync(&imageLayers, imageNames.filter { !$0.isEmpty }.count)
        if repaint {
            rendered = key
            for (i, b) in markers.enumerated() { paint(markerLayers[i], b, colors.text) }
            for (i, b) in titleBoxes.enumerated() { paint(titleLayers[i], b, colors.gray) }
        }
        for (i, b) in markers.enumerated() {
            let x = i == 0 ? g.leading : g.size.width - g.trailing - b.size.width
            markerLayers[i].frame = CGRect(x: x, y: g.focusY(b.size.height), width: b.size.width, height: b.size.height)
        }
        if let single {
            titleLayers[0].frame = CGRect(x: g.focusX(single.size.width), y: g.top, width: single.size.width, height: single.size.height)
            return
        }
        guard drawsTitles else { return }
        var imageIndex = 0
        for (i, b) in titles.enumerated() {
            let point = CGPoint(x: g.squareX(i), y: g.squareY)
            var rect = CGRect(x: min(max(point.x - b.size.width / 2 + 4, g.minX), g.size.width - b.size.width - g.minX), y: point.y - 15 - b.size.height, width: b.size.width, height: b.size.height)
            if i == titles.count - 1 { rect.origin.x = min(rect.minX, point.x + 5 - b.size.width) }
            if !options[i].image.isEmpty {
                let layer = imageLayers[imageIndex]
                imageIndex += 1
                let image = images?(options[i].image)
                let scale = max(1, contentsScale)
                let size = image.map { CGSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale) } ?? .zero
                layer.contents = image
                layer.contentsScale = scale
                layer.frame = CGRect(x: rect.minX - size.width + 4, y: rect.minY, width: size.width, height: size.height)
                rect.origin.x += 6
            }
            titleLayers[i].frame = rect
        }
    }

    private func counterMirrorTexts() {
        guard mirrored || textsMirrored else { return }
        textsMirrored = mirrored
        let transform = mirrored ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
        for layer in markerLayers + titleLayers + imageLayers where !CATransform3DEqualToTransform(layer.transform, transform) {
            layer.transform = transform
        }
    }

    private func paint(_ layer: CALayer, _ box: TextBox, _ color: CGColor) {
        layer.contentsScale = contentsScale
        layer.contents = TextRasterizer.draw(box, color: color, size: box.size, scale: contentsScale, inset: Insets(), align: .start, space: rasterSpace)
    }

    private func dotColor(_ index: Int, at position: CGFloat) -> CGColor? {
        guard let colors else { return nil }
        return CGFloat(index) <= position + 0.001 ? colors.accent : colors.gray
    }

    private func apply(position: CGFloat, animatedFrom from: CGFloat?) {
        guard let g = geometry, g.count > 0 else { return }
        let rest = g.thumbRect(at: position)
        thumb.frame = rest
        grayLine.bounds = CGRect(x: 0, y: 0, width: max(0, g.lineEnd - g.centerXUnclamped(at: position)), height: 2)
        for (i, dot) in dots.enumerated() { dot.backgroundColor = dotColor(i, at: position) }
        guard let from, abs(from - position) > 0.001 else {
            for l in [thumb, grayLine] + dots { l.removeAnimation(forKey: "stepSettle") }
            return
        }
        let begin = convertTime(now(), from: nil)
        let samples = 60
        let move = CAKeyframeAnimation(keyPath: "position.x")
        move.values = (0...samples).map { k in g.centerX(at: from + (position - from) * CGFloat(LoomStepSliderMotion.progress(Double(k) / Double(samples)))) }
        move.calculationMode = .linear
        let width = CABasicAnimation(keyPath: "bounds.size.width")
        width.fromValue = max(0, g.lineEnd - g.centerXUnclamped(at: from))
        width.toValue = grayLine.bounds.width
        width.timingFunction = LoomStepSliderMotion.timing
        for (layer, a) in [(thumb, move as CAAnimation), (grayLine, width as CAAnimation)] {
            a.duration = LoomStepSliderMotion.settleDuration
            a.beginTime = begin
            a.fillMode = .backwards
            layer.add(a, forKey: "stepSettle")
        }
        for (i, dot) in dots.enumerated() {
            var values: [CGColor] = []
            var times: [NSNumber] = [0]
            for k in 0...samples {
                let t = Double(k) / Double(samples)
                let p = from + (position - from) * CGFloat(LoomStepSliderMotion.progress(t))
                guard let c = dotColor(i, at: p) else { continue }
                if values.last != c {
                    if !values.isEmpty { times.append(NSNumber(value: t)) }
                    values.append(c)
                }
            }
            guard values.count > 1 else {
                dot.removeAnimation(forKey: "stepSettle")
                continue
            }
            times.append(1)
            let a = CAKeyframeAnimation(keyPath: "backgroundColor")
            a.values = values
            a.keyTimes = times
            a.calculationMode = .discrete
            a.duration = LoomStepSliderMotion.settleDuration
            a.beginTime = begin
            a.fillMode = .backwards
            dot.add(a, forKey: "stepSettle")
        }
    }

    private func animatePosition(from: CGFloat) {
        let target = targetPosition
        guard abs(from - target) > 0.001, !LoomStepSliderMotion.reduceMotion() else {
            settle = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            apply(position: target, animatedFrom: nil)
            CATransaction.commit()
            return
        }
        settle = Settle(from: from, to: target, begin: now())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(position: target, animatedFrom: from)
        CATransaction.commit()
    }

    private func stopPositionAnimation() {
        settle = nil
    }

    private var liftsOnPress: Bool { lensEnabled() && !LoomStepSliderMotion.reduceMotion() }

    private func updateLens(from previous: CGRect?, animation: LoomLensAnimation) {
        guard let g = geometry, g.count > 0, lensEnabled() else {
            if let lens {
                self.lens = nil
                lens.reset()
                lens.root.removeFromSuperlayer()
            }
            setThumbOpacity(1, animated: false)
            return
        }
        let rest = g.thumbRect(at: targetPosition)
        if lifted, lens == nil, let runtime = LoomLensRuntime.shared {
            let created = LoomLensLayers(runtime: runtime)
            lens = created
            lensHost.addSublayer(created.root)
            created.layoutHost(lensHost.bounds)
            created.update(lensFrame: previous ?? rest, progress: 0, backingScale: contentsScale, animation: .immediate, restingBlurRadius: 0, restingTint: nil, sources: [])
        }
        guard let lens else {
            setThumbOpacity(1, animated: false)
            return
        }
        lens.layoutHost(lensHost.bounds)
        lens.update(lensFrame: lifted ? g.liftedRect(around: rest) : rest, progress: lifted ? 1 : 0, backingScale: contentsScale, animation: animation, restingBlurRadius: 0, restingTint: nil, sources: [])
        setThumbOpacity(lifted && lens.hasSurface ? 0 : 1, animated: true)
    }

    private func setThumbOpacity(_ opacity: Float, animated: Bool) {
        guard thumb.opacity != opacity else { return }
        let previous = thumb.presentation()?.opacity ?? thumb.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumb.opacity = opacity
        if animated {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = previous
            a.toValue = opacity
            a.duration = LoomStepSliderMotion.fadeDuration
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            thumb.add(a, forKey: "stepFade")
        } else {
            thumb.removeAnimation(forKey: "stepFade")
        }
        CATransaction.commit()
    }

    private func cancelPendingSelection() {
        pendingSelect?.cancel()
        pendingSelect = nil
        committed = nil
    }

    @discardableResult
    func press(at p: CGPoint) -> Bool {
        guard let g = geometry, g.count > 0, g.pressArea.contains(p) else { return false }
        let from = renderedPosition
        let previous = g.thumbRect(at: from)
        tracking = true
        cancelPendingSelection()
        lifted = liftsOnPress
        setDragPosition(atX: p.x, g)
        animatePosition(from: from)
        updateLens(from: previous, animation: .spring(duration: LoomStepSliderMotion.lensDuration))
        return true
    }

    func drag(to p: CGPoint) {
        guard tracking, let g = geometry, g.count > 0 else { return }
        stopPositionAnimation()
        setDragPosition(atX: p.x, g)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(position: targetPosition, animatedFrom: nil)
        CATransaction.commit()
        updateLens(from: nil, animation: .immediate)
    }

    func release(commit: @escaping (Int) -> Void) {
        guard tracking, options.count > 0 else { return }
        let from = renderedPosition
        let previous = geometry?.thumbRect(at: from)
        tracking = false
        lifted = false
        let index = min(max(Int(targetPosition.rounded()), 0), options.count - 1)
        dragPosition = nil
        current = index
        animatePosition(from: from)
        updateLens(from: previous, animation: .spring(duration: LoomStepSliderMotion.lensDuration))
        cancelPendingSelection()
        guard hostCurrent != current else { return }
        committed = (current, now() + LoomStepSliderMotion.applyDelay + LoomStepSliderMotion.commitHold)
        let work = DispatchWorkItem { [weak self] in
            self?.pendingSelect = nil
            commit(index)
        }
        pendingSelect = work
        schedule(LoomStepSliderMotion.applyDelay, work)
    }

    func cancelTracking() {
        guard tracking || lifted else { return }
        tracking = false
        lifted = false
        dragPosition = nil
        stopPositionAnimation()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(position: targetPosition, animatedFrom: nil)
        CATransaction.commit()
        lens?.reset()
        setThumbOpacity(1, animated: false)
    }

    func step(_ delta: Int) -> Int? {
        guard options.count > 0 else { return nil }
        let next = min(options.count - 1, max(0, current + delta))
        guard next != current else { return nil }
        cancelPendingSelection()
        current = next
        stopPositionAnimation()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apply(position: targetPosition, animatedFrom: nil)
        CATransaction.commit()
        updateLens(from: nil, animation: .immediate)
        return next
    }

    private func setDragPosition(atX x: CGFloat, _ g: LoomStepSliderGeometry) {
        let position = g.position(atX: x)
        dragPosition = position
        current = Int(position.rounded())
    }

    func reset() {
        cancelPendingSelection()
        tracking = false
        lifted = false
        dragPosition = nil
        settle = nil
        configured = false
        rendered = nil
        box = nil
        colors = nil
        geometry = nil
        options = []
        current = 0
        hostCurrent = 0
        lens?.reset()
        lens?.root.removeFromSuperlayer()
        lens = nil
        thumb.opacity = 1
        for l in [thumb, grayLine] + dots { l.removeAllAnimations() }
    }
}
