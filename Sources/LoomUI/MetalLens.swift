import AppKit
import IOSurface
import LoomCore
import Metal

final class LoomMetalLens {
    private static let live = NSHashTable<LoomMetalLens>.weakObjects()

    static func drawAll() {
        for lens in live.allObjects { lens.draw() }
    }

    let pill = LoomLensLayers.plain()
    let output = LoomMetalGlassLayer()
    private var link: LoomFrameLink?
    private var surfaces: [IOSurface] = []
    private var next = 0
    private(set) var inFlight = 0
    private var x = MetalGlassSpringValue(0), y = MetalGlassSpringValue(0), w = MetalGlassSpringValue(0), h = MetalGlassSpringValue(0)
    private var p = MetalGlassSpringValue(0)
    private var placed = false
    private var queued: [(receipt: Double, target: [Double], progress: Double)] = []
    private var dark = false
    private(set) var draws = 0
    private(set) var lastSeconds = 0.0
    var scale: CGFloat = 2

    init(in host: CALayer) {
        output.anchorPoint = .zero
        output.contentsGravity = .resize
        pill.isHidden = true
        for l in [pill, output] { host.addSublayer(l) }
        LoomMetalLens.live.add(self)
    }

    deinit { link?.invalidate() }

    var progress: CGFloat { CGFloat(min(1, max(0, value(p, at: LoomMetalLens.now())))) }

    static func now() -> Double { LoomMetalGlass.clock?() ?? LoomScreenFrames.shared.modelTime }

    private static var grid: MetalGlassSegmentedLens.FrameGrid? {
        LoomMetalGlass.clock == nil ? LoomScreenFrames.shared.frameGrid : LoomMetalGlass.frameGrid
    }

    private func value(_ v: MetalGlassSpringValue, at t: Double) -> Double {
        v.value(at: t, steps: v.quantum > 0 ? LoomMetalLens.grid?.linkSteps(from: v.startTime, to: t, rate: 300) : nil)
    }

    private func startQueued(waiting: Bool) {
        while let next = queued.first {
            let start: Double
            if LoomMetalGlass.clock != nil {
                start = next.receipt
            } else if let grid = LoomMetalLens.grid {
                start = grid.target(after: next.receipt, frames: 0)
                guard grid.delivered(start) else { return }
            } else if waiting {
                return
            } else {
                start = LoomMetalLens.now()
            }
            queued.removeFirst()
            retarget(next.target, progress: next.progress, at: start)
        }
    }

    private func retarget(_ target: [Double], progress: Double, at t: Double) {
        let current = x.value(at: t) + w.value(at: t) / 2
        let moves = abs(current - (target[0] + target[2] / 2)) > 1
        let spring: MetalGlassSpring
        if progress > p.target {
            spring = moves ? .move : .lift
        } else if progress < p.target {
            spring = moves ? .move : .drop
        } else {
            spring = .move
        }
        let q = MetalGlassPress.clockStep
        x.retarget(target[0], spring: spring, at: t, quantum: q)
        y.retarget(target[1], spring: spring, at: t, quantum: q)
        w.retarget(target[2], spring: spring, at: t, quantum: q)
        h.retarget(target[3], spring: spring, at: t, quantum: q)
        p.retarget(progress, spring: spring, at: t, quantum: q)
    }

    func update(frame: CGRect, progress: CGFloat, scale: CGFloat, restingTint: CGColor?, animation: LoomLensAnimation) {
        self.scale = scale
        if let c = restingTint?.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components, c.count >= 3 {
            dark = (c[0] + c[1] + c[2]) / 3 > 0.5
        }
        let target = [Double(frame.minX), Double(frame.minY), Double(frame.width), Double(frame.height)]
        if !placed || animation.duration <= 0 || LoomMetalGlass.stills {
            x = MetalGlassSpringValue(target[0])
            y = MetalGlassSpringValue(target[1])
            w = MetalGlassSpringValue(target[2])
            h = MetalGlassSpringValue(target[3])
            p = MetalGlassSpringValue(Double(progress))
            placed = true
            queued = []
        } else {
            let receipt = LoomMetalGlass.clock?() ?? LoomScreenFrames.shared.hostTime()
            queued.append((receipt, target, Double(progress)))
            startQueued(waiting: true)
        }
        DispatchQueue.main.async { [weak self] in self?.draw() }
        guard link == nil, !LoomMetalGlass.stills else { return }
        link = LoomScreenFrames.shared.link(maxFps: 0) { [weak self] _ in
            guard let self else { return }
            self.startQueued(waiting: false)
            DispatchQueue.main.async { [weak self] in self?.draw() }
            let t = LoomMetalLens.now()
            if self.queued.isEmpty, [self.x, self.y, self.w, self.h, self.p].allSatisfy({ $0.isSettled(at: t) }), self.inFlight == 0 {
                self.link?.invalidate()
                self.link = nil
                DispatchQueue.main.async { [weak self] in self?.draw() }
            }
        }
    }

    func remove() {
        link?.invalidate()
        link = nil
        for l in [pill, output] {
            l.removeAllAnimations()
            l.removeFromSuperlayer()
        }
        output.contents = nil
        surfaces = []
        queued = []
        placed = false
    }

    func draw() {
        guard #available(macOS 10.14, *), let host = output.superlayer, let pipelines = LoomMetalGlassPipelines.shared, placed else { return }
        let t = LoomMetalGlass.stills ? (LoomMetalGlass.clock?() ?? CACurrentMediaTime() + 10) : LoomMetalLens.now()
        let progress = min(1, max(0, value(p, at: t)))
        let frame = CGRect(x: value(x, at: t), y: value(y, at: t), width: max(0, value(w, at: t)), height: max(0, value(h, at: t)))
        guard frame.width >= 2, frame.height >= 2 else {
            output.contents = nil
            return
        }
        if !LoomMetalGlass.stills, inFlight >= 2 { return }
        var root: CALayer = host
        while let up = root.superlayer, !(up.delegate is NSView) { root = up }
        let start = CACurrentMediaTime()
        let rect = host.convert(frame, to: root)
        let canvas = [Double(root.bounds.width), Double(root.bounds.height)]
        guard var lens = LoomGlassSegmentedScenes.lens(frame: rect, canvas: canvas, scale: Double(scale)) else { return }
        lens.renderOptions.targetGamma = 2.2
        guard let plan = LoomMetalGlassGroup.plan(lens, pad: 4),
              let copy = LoomLayerCopy(root, presentation: !LoomMetalGlass.stills, limit: LoomLayerCopyLimit(stop: output, skipped: [], clip: plan.canvas)),
              let backdrop = pipelines.capture(copy, origin: plan.canvas.origin, width: plan.width, height: plan.height, scale: scale,
                                               background: root.backgroundColor ?? CGColor(gray: 1, alpha: 1), space: LoomRasterSpace.sRGB, owner: self) else { return }
        if surfaces.count < 3 || surfaces[0].width != plan.width || surfaces[0].height != plan.height {
            surfaces = (0..<3).compactMap { _ in LoomShaders.shared.makeStillTarget(width: plan.width, height: plan.height)?.0 }
            next = 0
        }
        guard surfaces.count == 3,
              let target = pipelines.device.makeTexture(descriptor: LoomMetalGlassPipelines.surfaceDescriptor(plan.width, plan.height), iosurface: surfaces[next], plane: 0) else { return }
        let local = CGRect(x: rect.minX - plan.canvas.minX, y: rect.minY - plan.canvas.minY, width: rect.width, height: rect.height)
        let pillOffset = dark ? 0.08 : -0.08
        let s = Double(scale)
        let isDark = dark
        let content: (MTLCommandBuffer, MTLTexture) -> Bool = { cb, out in
            if pipelines.drawsGPUI(plan, over: out, commandBuffer: cb, build: {
                $0.lens(rect: rect, canvas: canvas, scale: s, progress: Double(progress), dark: isDark, plan: plan.core)
            }) { return true }
            let saved = pipelines.gcOrigin
            pipelines.gcOrigin = [Float(plan.originPixels[0]), Float(plan.originPixels[1]), Float(s)]
            defer { pipelines.gcOrigin = saved }
            if progress < 1, !pipelines.vibrant(cb, out, LoomGlassVibrant(matrix: LoomGlassVibrant.offset(pillOffset), opacity: 1 - progress,
                                                                           shape: (rect, Double(rect.height) / 2)),
                                                canvas: CGSize(width: canvas[0], height: canvas[1]), scale: s, gamma: 2.2) { return false }
            guard progress > 0.001 else { return true }
            let z = MetalGlassPress.lensSourceSize(lens: local, scale: s)
            return pipelines.encode(plan, source: out, out: out, commandBuffer: cb, foregroundAspect: Double(z.width / z.height), layerOpacity: progress)
        }
        let surface = surfaces[next]
        next = (next + 1) % 3
        let place = { [weak self, weak host] in
            guard let self, let host else { return }
            let f = host.convert(plan.canvas, from: root)
            if self.output.frame != f { self.output.frame = f }
            if self.output.contentsScale != self.scale { self.output.contentsScale = self.scale }
            if self.output.opacity != 1 { self.output.opacity = 1 }
        }
        if LoomMetalGlass.stills {
            guard pipelines.renderControl(plan, backdrop: backdrop, overlay: target, keepComposite: true, content: content) != nil else { return }
            output.contents = LoomShaders.readBack(target)
            place()
        } else {
            inFlight += 1
            guard pipelines.renderControl(plan, backdrop: backdrop, overlay: target, keepComposite: false, content: content, completion: { [weak self] ok, _ in
                guard let self else { return }
                self.inFlight -= 1
                guard ok else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.output.contents = surface
                place()
                CATransaction.commit()
            }) != nil else {
                inFlight -= 1
                return
            }
        }
        draws += 1
        lastSeconds = CACurrentMediaTime() - start
    }
}
