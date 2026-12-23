import Foundation
import LoomCore

final class LoomMetalLens {
    private static var lenses = LoomWeakSet<LoomMetalLens>()

    static func drawAll() {
        for lens in lenses.live { lens.draw() }
    }

    let pill = LoomLensLayers.plain()
    let output = LoomMetalGlassLayer()
    let raised = LoomMetalGlassLayer()
    var sources: [LoomLensSource] = []
    private weak var items: CALayer?
    private var picked = false
    private var link: LoomFrameLink?
    private var surfaces = LoomSurfaceRing<LoomGlassSurface>()
    private(set) var inFlight = 0
    private var springs = LoomGlassLensSprings()
    private var flex = GlassLensFlex()
    private var dark = false
    private(set) var draws = 0
    private(set) var lastSeconds = 0.0
    var scale: CGFloat = 2

    init(in host: LoomHostLayer) {
        for l in [output, raised] {
            l.anchorPoint = .zero
            l.contentsGravity = .resize
        }
        pill.isHidden = true
        for l in [pill, output] { host.appKitLayer?.addSublayer(l) }
        LoomMetalLens.lenses.insert(self)
    }

    deinit { link?.invalidate() }

    func raise(over items: CALayer, picked: Bool = false) {
        self.items = items
        self.picked = picked
        springs.followsTabs = true
        guard let parent = items.superlayer else { return raised.removeFromSuperlayer() }
        let layers = parent.sublayers ?? []
        guard let index = layers.firstIndex(of: items) else { return }
        if raised.superlayer !== parent || layers.firstIndex(of: raised) != index + 1 { parent.insertSublayer(raised, above: items) }
    }

    private var raises: Bool { items != nil && raised.superlayer != nil && (picked || !sources.isEmpty) }
    private var rests: Bool { items != nil && raised.superlayer != nil && progress <= 0.001 }

    var progress: CGFloat { CGFloat(springs.optics(at: LoomMetalLens.now(), grid: LoomMetalLens.grid)) }

    static func now() -> Double { LoomMetalGlass.clock?() ?? LoomScreenFrames.shared.modelTime }

    private static var grid: MetalGlassSegmentedLens.FrameGrid? {
        LoomMetalGlass.clock == nil ? LoomScreenFrames.shared.frameGrid : LoomMetalGlass.frameGrid
    }

    private func startQueued(waiting: Bool) {
        springs.startQueued(replaying: LoomMetalGlass.clock != nil, grid: LoomMetalLens.grid, timerTime: waiting ? nil : LoomMetalLens.now())
    }

    func update(frame: CGRect, progress: CGFloat, scale: CGFloat, restingTint: CGColor?, animation: LoomLensAnimation) {
        self.scale = scale
        if let c = restingTint?.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components, c.count >= 3 {
            dark = (c[0] + c[1] + c[2]) / 3 > 0.5
        }
        pill.backgroundColor = restingTint
        if !springs.isPlaced || animation.duration <= 0 || LoomMetalGlass.stills {
            springs.place(frame, progress: Double(progress))
            flex.reset()
        } else {
            springs.move(to: frame, progress: Double(progress), receipt: LoomMetalGlass.clock?() ?? LoomScreenFrames.shared.hostTime())
            startQueued(waiting: true)
        }
        DispatchQueue.main.async { [weak self] in self?.draw() }
        guard link == nil, !LoomMetalGlass.stills else { return }
        link = LoomScreenFrames.shared.link(maxFps: 0) { [weak self] _ in
            guard let self else { return }
            self.startQueued(waiting: false)
            DispatchQueue.main.async { [weak self] in self?.draw() }
            if self.springs.isSettled(at: LoomMetalLens.now()), self.flex.isSettled(at: LoomMetalLens.now()), self.inFlight == 0, !self.raises || self.progress <= 0.001 {
                self.link?.invalidate()
                self.link = nil
                DispatchQueue.main.async { [weak self] in self?.draw() }
            }
        }
    }

    func remove() {
        link?.invalidate()
        link = nil
        for l in [pill, output, raised] {
            l.removeAllAnimations()
            l.removeFromSuperlayer()
        }
        output.contents = nil
        surfaces.clear()
        raised.contents = nil
        sources = []
        springs.remove()
    }

    private func show(pill frame: CGRect) {
        LoomLayerTransaction.still {
            pill.isHidden = false
            pill.position = frame.origin
            pill.bounds = CGRect(origin: .zero, size: frame.size)
            pill.cornerRadius = min(frame.width, frame.height) / 2
            for l in [output, raised] where l.contents != nil { l.contents = nil }
        }
    }

    private func itemsLayer(_ items: CALayer, lens frame: CGRect, progress: CGFloat, lift: CGFloat) -> CALayer? {
        let live = !LoomMetalGlass.stills
        guard let host = output.superlayer, let whole = LoomLayerCopy(items, presentation: live) else { return nil }
        let lens = items.convert(frame, from: host), radius = min(lens.width, lens.height) / 2
        let magnification = 1 + 0.16 * lift
        let magnified = sources.compactMap { source -> CALayer? in
            let frame = items.convert(source.layer.bounds, from: source.layer)
            guard frame.intersects(lens), let copy = LoomLayerCopy(source.layer, presentation: live) else { return nil }
            let layer = LoomLensLayers.plain(), item = copy.make()
            item.anchorPoint = .zero
            item.position = frame.origin
            item.transform = CATransform3DIdentity
            layer.setAffineTransform(CGAffineTransform(translationX: frame.midX * (1 - magnification), y: frame.midY * (1 - magnification)).scaledBy(x: magnification, y: magnification))
            layer.addSublayer(item)
            return layer
        }
        let out = LoomLensLayers.plain(), base = LoomLensLayers.plain(), inside = LoomLensLayers.plain()
        out.bounds = items.bounds
        let shade = LoomLensLayers.plain()
        shade.frame = lens
        shade.cornerRadius = radius
        shade.backgroundColor = pill.backgroundColor
        shade.opacity = Float(1 - progress)
        out.addSublayer(shade)
        base.frame = items.bounds
        let copy = whole.make()
        copy.anchorPoint = .zero
        copy.position = .zero
        copy.transform = CATransform3DIdentity
        base.addSublayer(copy)
        out.addSublayer(base)
        guard !magnified.isEmpty else { return out }
        let hole = CAShapeLayer(), path = CGMutablePath()
        path.addRect(items.bounds.union(lens).insetBy(dx: -64, dy: -64))
        path.addRoundedRect(in: lens, cornerWidth: radius, cornerHeight: radius)
        hole.path = path
        hole.fillRule = .evenOdd
        base.mask = hole
        inside.frame = lens
        inside.bounds.origin = lens.origin
        inside.cornerRadius = radius
        inside.masksToBounds = true
        for layer in magnified { inside.addSublayer(layer) }
        out.addSublayer(inside)
        out.addSublayer(innerShadow(lens, radius: radius, opacity: progress))
        return out
    }

    private func innerShadow(_ lens: CGRect, radius: CGFloat, opacity: CGFloat) -> CALayer {
        let clip = LoomLensLayers.plain(), ring = CAShapeLayer(), path = CGMutablePath()
        clip.frame = lens
        clip.cornerRadius = radius
        clip.masksToBounds = true
        path.addRect(clip.bounds.insetBy(dx: -32, dy: -32))
        path.addRoundedRect(in: clip.bounds.insetBy(dx: -1, dy: -1), cornerWidth: radius + 1, cornerHeight: radius + 1)
        ring.frame = clip.bounds
        ring.path = path
        ring.fillRule = .evenOdd
        ring.fillColor = CGColor(gray: 0, alpha: 1)
        ring.shadowColor = CGColor(gray: 0, alpha: 1)
        ring.shadowOffset = CGSize(width: 0, height: 7)
        ring.shadowRadius = 3
        ring.shadowOpacity = Float(0.06 * opacity)
        clip.addSublayer(ring)
        return clip
    }

    private func shownCenter(_ frame: CGRect, in host: CALayer) -> Double {
        let root = LoomMetalGlassLayer.captureRoot(for: host), point = CGPoint(x: frame.midX, y: frame.midY)
        guard let shown = host.presentation(), let top = root.presentation() else { return Double(host.convert(point, to: root).x) }
        return Double(shown.convert(point, to: top).x)
    }

    func draw() {
        guard #available(macOS 10.14, *), let host = output.superlayer, let pipelines = LoomMetalGlassPipelines.shared, springs.isPlaced else { return }
        let t = LoomMetalGlass.stills ? (LoomMetalGlass.clock?() ?? LoomHostClock.now + 10) : LoomMetalLens.now()
        let grid = LoomMetalLens.grid
        let progress = springs.optics(at: t, grid: grid)
        let lift = springs.progress(at: t, grid: grid)
        var frame = springs.frame(at: t, grid: grid)
        if springs.followsTabs, !LoomMetalGlass.stills {
            let goal = springs.goal
            frame = flex.apply(to: frame, at: t)
            flex.follow(shownCenter(frame, in: host), from: shownCenter(goal, in: host), size: goal.size, lifted: lift > 0.001, at: t, period: grid?.period ?? 1.0 / 60)
        }
        guard frame.width >= 2, frame.height >= 2 else {
            output.contents = nil
            raised.contents = nil
            return
        }
        if items != nil, raised.superlayer != nil, progress <= 0.001 { return show(pill: frame) }
        pill.isHidden = true
        let shown = raises ? raised : output, hidden = raises ? output : raised
        if !LoomMetalGlass.stills, inFlight >= 2 { return }
        let root = LoomMetalGlassLayer.captureRoot(for: host, still: LoomMetalGlass.stills)
        let start = LoomHostClock.now
        let rect = host.convert(frame, to: root)
        let canvas = [Double(root.bounds.width), Double(root.bounds.height)]
        guard var lens = MetalGlassControlScenes.lens(frame: rect, canvas: canvas, scale: Double(scale), followsTabs: springs.followsTabs) else { return }
        let space = LoomMetalGlass.stills ? LoomMetalGlassSpace.sRGB : .shown(under: root)
        lens.renderOptions.targetGamma = space.gamma
        guard let plan = LoomMetalGlassGroup.plan(lens, pad: raises ? 28 : 4),
              let copy = LoomLayerCopy(root, presentation: !LoomMetalGlass.stills, limit: LoomLayerCopyLimit(stop: output, skipped: [], clip: plan.canvas)),
              let backdrop = pipelines.capture(copy, origin: plan.canvas.origin, width: plan.width, height: plan.height, scale: scale,
                                               background: root.backgroundColor ?? CGColor(gray: 1, alpha: 1), space: space.cgSpace, owner: self) else { return }
        guard let surface = surfaces.current(space: space.name, fits: { $0.width == plan.width && $0.height == plan.height },
                                             make: { LoomShaders.shared.makeStillTarget(width: plan.width, height: plan.height, space: space.cgSpace.copyPropertyList())?.0 }),
              let target = pipelines.device.makeTexture(descriptor: LoomMetalGlassPipelines.surfaceDescriptor(plan.width, plan.height), iosurface: surface, plane: 0) else { return }
        var icons: MTLTexture?
        if raises, let items {
            guard let made = itemsLayer(items, lens: frame, progress: CGFloat(progress), lift: CGFloat(lift)) else { return }
            let grown = items.convert(items.bounds, to: root), origin = items.convert(plan.canvas.origin, from: root)
            let growth = CGSize(width: grown.width / max(1, items.bounds.width), height: grown.height / max(1, items.bounds.height))
            let sheet = LoomLensLayers.plain()
            made.setAffineTransform(CGAffineTransform(scaleX: growth.width, y: growth.height))
            sheet.addSublayer(made)
            icons = pipelines.capture(origin: CGPoint(x: origin.x * growth.width, y: origin.y * growth.height), width: plan.width, height: plan.height, scale: scale,
                                      background: CGColor(gray: 0, alpha: 0), space: space.cgSpace, owner: raised) { sheet }
            guard icons != nil else { return }
        }
        let keep = icons == nil ? nil : LoomMetalGlassPipelines.keep(rect.offsetBy(dx: -plan.canvas.minX, dy: -plan.canvas.minY), radius: Double(rect.height) / 2, scale: Double(scale))
        let content = pipelines.lensContent(plan, rect: rect, canvas: canvas, scale: Double(scale), progress: progress, dark: dark, items: items.flatMap { items in icons.map { ($0, items.convert(items.bounds, to: root)) } })
        surfaces.advance()
        let place = { [weak self] in
            guard let self, let parent = shown.superlayer else { return }
            let f = parent.convert(plan.canvas, from: root)
            if shown.frame != f { shown.frame = f }
            if shown.contentsScale != self.scale { shown.contentsScale = self.scale }
            if shown.opacity != 1 { shown.opacity = 1 }
            if hidden.contents != nil { hidden.contents = nil }
        }
        if LoomMetalGlass.stills {
            guard pipelines.renderControl(plan, backdrop: backdrop, overlay: target, keep: keep, keepComposite: true, content: content) != nil else { return }
            shown.contents = LoomShaders.readBack(target)
            place()
        } else {
            inFlight += 1
            guard pipelines.renderControl(plan, backdrop: backdrop, overlay: target, keep: keep, keepComposite: false, content: content, completion: { [weak self] ok, _ in
                guard let self else { return }
                self.inFlight -= 1
                guard ok, self.springs.isPlaced, !self.rests else { return }
                LoomLayerTransaction.still {
                    shown.contents = surface
                    place()
                }
            }) != nil else {
                inFlight -= 1
                return
            }
        }
        draws += 1
        lastSeconds = LoomHostClock.now - start
    }
}
