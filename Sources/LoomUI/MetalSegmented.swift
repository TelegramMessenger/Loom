import AppKit
import LoomCore

enum LoomGlassSegmentedText {
    static let font = LoomFont.systemFont(ofSize: CGFloat(MetalGlassSegmentedLayout.fontSize))

    static func advance(_ s: String) -> Double {
        Double(LoomCoreTextBackend.line(s, font: font).metrics.width)
    }

    static func layout(_ labels: [String], size: MetalGlassSegmentSize) -> MetalGlassSegmentedLayout {
        MetalGlassSegmentedLayout(labels: labels, advances: labels.map(advance), size: size)
    }
}

struct LoomGlassVibrant {
    var matrix: [Double]
    var clamp: Double = 1
    var opacity: Double = 1
    var shape: (CGRect, Double)?
    var mask: (MTLTexture, CGRect)?
    var clip: (CGRect, Double)?
    var knock: (CGRect, Double)?
    var boxShadow: (CGPoint, Double)?
    var shadowBaseSide: Double?
    var offscreen8 = false
    var glow = false
    var direct = false

    static func offset(_ o: Double) -> [Double] { MetalGlassVibrant.offset(o) }

    var core: MetalGlassVibrant {
        MetalGlassVibrant(matrix: matrix, clamp: clamp, opacity: opacity, shape: shape, mask: mask?.1, clip: clip, knock: knock,
                          boxShadow: boxShadow, shadowBaseSide: shadowBaseSide, offscreen8: offscreen8, glow: glow, direct: direct)
    }
}

extension LoomGlassVibrant {
    init(_ v: MetalGlassVibrant) {
        self.init(matrix: v.matrix, clamp: v.clamp, opacity: v.opacity, shape: v.shape, clip: v.clip, knock: v.knock, boxShadow: v.boxShadow,
                  shadowBaseSide: v.shadowBaseSide, offscreen8: v.offscreen8, glow: v.glow, direct: v.direct)
    }
}

@available(macOS 10.14, *)
extension LoomMetalGlassPipelines {
    func clipped(_ cb: MTLCommandBuffer, _ out: MTLTexture, plan: LoomMetalGlassGroup.Plan) -> MTLTexture? {
        guard let src = snapshot(cb, out, role: "control.clipsrc"), let dst = cached("control.clipped", out.width, out.height, out.pixelFormat),
              let state = pipeline("canvas_vert", "gc_clip_frag", out.pixelFormat, blend: false) else { return nil }
        let u = MetalGlassPacker.pack(scene: plan.shader, capture: plan.pyramid.geometry)
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = dst
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return nil }
        enc.setRenderPipelineState(state)
        enc.setVertexBytes(u, length: u.count * 4, index: 1)
        enc.setFragmentBytes(u, length: u.count * 4, index: 1)
        enc.setFragmentTexture(src, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        return dst
    }

    func controlPass(_ cb: MTLCommandBuffer, _ out: MTLTexture, _ fragment: String, canvas: CGSize, params: [Float], texture: MTLTexture?,
                     texture1: MTLTexture? = nil, uniforms: [Float]? = nil) -> Bool {
        let fetchFree = !framebufferFetch && LoomMetalGlassPipelines.fetchFree.contains(fragment)
        var fb: MTLTexture?
        if fetchFree {
            fb = snapshot(cb, out, role: "control.fb")
            if fb == nil { return false }
        }
        guard let state = pipeline("gc_vert", fetchFree ? fragment + "_tex" : fragment, out.pixelFormat, blend: false) else { return false }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = out
        rp.colorAttachments[0].loadAction = .load
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return false }
        enc.setRenderPipelineState(state)
        let c = gcC(CGSize(width: canvas.width, height: canvas.height))
        enc.setVertexBytes(c, length: c.count * 4, index: 1)
        enc.setFragmentBytes(params, length: params.count * 4, index: 2)
        if let uniforms { enc.setFragmentBytes(uniforms, length: uniforms.count * 4, index: 3) }
        if let texture { enc.setFragmentTexture(texture, index: 0) }
        if let texture1 { enc.setFragmentTexture(texture1, index: 1) }
        if let fb { enc.setFragmentTexture(fb, index: 6) }
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        return true
    }

    static func layerOpacity(_ o: Double) -> Double { MetalGlassVibrant.layerOpacity(o) }

    func vibrant(_ cb: MTLCommandBuffer, _ out: MTLTexture, _ v: LoomGlassVibrant, canvas: CGSize, scale: Double, gamma: Double) -> Bool {
        let p = v.core.parameters(canvas: canvas, scale: scale, gamma: gamma)
        if v.glow && !v.direct {
            guard let snap = snapshot(cb, out, role: "control.glowsnap"), let off = cached("control.glowoff", out.width, out.height, out.pixelFormat),
                  let state = pipeline("gc_vert", "gc_vibrant_off_frag", out.pixelFormat, blend: false) else { return false }
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = off
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rp.colorAttachments[0].storeAction = .store
            guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return false }
            enc.setRenderPipelineState(state)
            let c = gcC(CGSize(width: canvas.width, height: canvas.height))
            enc.setVertexBytes(c, length: c.count * 4, index: 1)
            enc.setFragmentBytes(p, length: p.count * 4, index: 2)
            if let m = v.mask?.0 { enc.setFragmentTexture(m, index: 0) }
            enc.setFragmentTexture(snap, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
            return overPass(cb, out, "gc_over_frag", canvas: canvas, params: [], texture: off)
        }
        return controlPass(cb, out, "gc_vibrant_frag", canvas: canvas, params: p, texture: v.mask?.0)
    }
}

final class LoomGlassLabelRaster {
    private var cache: [String: MTLTexture] = [:]
    private var coverages: [String: GlassProgramMask] = [:]

    func coverage(_ text: String, origin: CGPoint, scale s: Double, light: Bool) -> GlassProgramMask? {
        guard let place = place(text, origin: origin, scale: s, light: light) else { return nil }
        if var kept = coverages[place.key] {
            kept.rect = place.rect
            return kept
        }
        guard let coverage = draw(text, at: place, scale: s, light: light)?.loomCoverage else { return nil }
        let mask = GlassProgramMask(coverage: coverage, width: place.width, height: place.height, rect: place.rect)
        if coverages.count > 256 { coverages.removeAll() }
        coverages[place.key] = mask
        return mask
    }

    func mask(_ text: String, origin: CGPoint, scale s: Double, light: Bool, device: MTLDevice) -> (MTLTexture, CGRect)? {
        guard let place = place(text, origin: origin, scale: s, light: light) else { return nil }
        if let t = cache[place.key] { return (t, place.rect) }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: place.width, height: place.height, mipmapped: false)
        d.usage = [.shaderRead]
        d.storageMode = .shared
        guard let ctx = draw(text, at: place, scale: s, light: light), let data = ctx.data, let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, place.width, place.height), mipmapLevel: 0, withBytes: data, bytesPerRow: ctx.bytesPerRow)
        if cache.count > 256 { cache.removeAll() }
        cache[place.key] = tex
        return (tex, place.rect)
    }

    private func place(_ text: String, origin: CGPoint, scale s: Double, light: Bool) -> LoomGlassLabelPlacement? {
        LoomGlassLabelPlacement(text, advance: LoomGlassSegmentedText.advance(text), origin: origin, scale: s, light: light)
    }

    private func draw(_ text: String, at place: LoomGlassLabelPlacement, scale s: Double, light: Bool) -> CGContext? {
        guard let ctx = CGContext(data: nil, width: place.width, height: place.height, bitsPerComponent: 8, bytesPerRow: place.width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSubpixelQuantization(true)
        ctx.setShouldSubpixelQuantizeFonts(true)
        ctx.translateBy(x: place.baseline.x, y: place.baseline.y)
        ctx.scaleBy(x: s, y: s)
        LoomCoreTextBackend.line(text, font: LoomGlassSegmentedText.font, ink: CGColor(gray: light ? 1 : 0, alpha: 1)).draw(in: ctx, at: .zero)
        return ctx
    }
}

@available(macOS 10.14, *)
final class LoomGlassSegmentedRenderer {
    static let shared = LoomGlassSegmentedRenderer()
    let labels = LoomGlassLabelRaster()
    static let pad: Double = 12

    func plan(_ f: LoomGlassSegmentedFrame, canvas: [Double], scale: Double, gamma: Double) -> (LoomMetalGlassGroup.Plan, MetalGlassScene)? {
        guard let base = LoomGlassSegmentedScenes.platter(f.layout.size, dark: f.dark, key: f.key),
              let made = f.core.plan(platter: base, canvas: canvas, scale: scale, gamma: gamma) else { return nil }
        return (LoomMetalGlassGroup.Plan(made.plan), made.platter)
    }

    func encode(_ f: LoomGlassSegmentedFrame, plan: LoomMetalGlassGroup.Plan, pipelines: LoomMetalGlassPipelines, source: MTLTexture,
                out: MTLTexture, commandBuffer cb: MTLCommandBuffer) -> Bool {
        let l = f.layout, st = f.state, s = plan.scene.scale
        let gamma = plan.scene.renderOptions.targetGamma
        let canvas = CGSize(width: plan.root.canvas[0], height: plan.root.canvas[1])
        let saved = pipelines.gcOrigin
        pipelines.gcOrigin = [Float(plan.originPixels[0]), Float(plan.originPixels[1]), Float(s)]
        defer { pipelines.gcOrigin = saved }
        let flex = st.platter.scale
        let pr = f.core.flexed(CGRect(origin: .zero, size: l.controlSize))
        let shape = LoomGlassSegmentedLensShape(f)
        let lens = shape.frame, lensR = shape.radius
        let labelM = LoomGlassVibrant.offset(f.labelOffset)
        func labelMask(_ i: Int) -> (MTLTexture, CGRect)? {
            let at = GlassProgramSegmented.labelBaseline(l, index: i)
            return labels.mask(l.labels[i], origin: CGPoint(x: at.x + f.origin.x, y: at.y + f.origin.y), scale: s, light: f.dark, device: pipelines.device)
        }
        let platterDone = pipelines.encode(plan, source: source, out: out, commandBuffer: cb) { cb in
            if st.lifted && st.p > 0,
               var ds = LoomGlassSegmentedScenes.lens(frame: shape.unflexed, canvas: [Double(canvas.width / flex), Double(canvas.height / flex)], scale: s * flex) {
                guard let pc = pipelines.clipped(cb, out, plan: plan), let snap = pipelines.snapshot(cb, out, role: "control.snap") else { return false }
                ds.elements[0].gradientOvalization = 0.5
                if let transform = shape.transform { ds.shapeTransform = transform }
                let d: [Float] = [Float(lens.minX * s), Float(lens.minY * s), Float(lens.maxX * s), Float(lens.maxY * s),
                                  Float(l.size.displacementHeight), Float(9 * st.p * s * flex), Float(flex)]
                ds.originPx = [Double(plan.originPixels[0]), Double(plan.originPixels[1])]
                guard pipelines.controlPass(cb, out, "gc_displace_native_frag", canvas: canvas, params: d, texture: snap, texture1: pc,
                                            uniforms: MetalGlassPacker.pack(scene: ds, capture: plan.pyramid.geometry)) else { return false }
            }
            let pillOp = st.lifted ? LoomMetalGlassPipelines.layerOpacity(1 - st.p) : 1
            if pillOp > 0 {
                for _ in 0..<max(1, st.pillLayers) {
                    if !pipelines.vibrant(cb, out, LoomGlassVibrant(matrix: LoomGlassVibrant.offset(f.pillOffset), opacity: pillOp, shape: (lens, lensR),
                                                                    clip: (pr, Double(pr.height) / 2)),
                                          canvas: canvas, scale: s, gamma: gamma) { return false }
                }
            }
            if !st.lifted, l.count > st.selected, let (t, r) = labelMask(st.selected),
               !pipelines.vibrant(cb, out, LoomGlassVibrant(matrix: labelM, mask: (t, f.contentLabelRect(r))), canvas: canvas, scale: s, gamma: gamma) { return false }
            for i in 0..<l.count {
                guard let (t, r) = labelMask(i) else { continue }
                var v = LoomGlassVibrant(matrix: labelM, mask: (t, f.contentLabelRect(r)), knock: (lens, lensR))
                v.offscreen8 = true
                if !pipelines.vibrant(cb, out, v, canvas: canvas, scale: s, gamma: gamma) { return false }
            }
            return LoomGlassSegmentedRenderer.glows(st.platter, shape: pr, map: { f.core.flexed($0) }, scale: flex, pipelines: pipelines, cb: cb, out: out, canvas: canvas, s: s, gamma: gamma, dark: f.dark)
        }
        guard platterDone else { return false }
        guard st.lifted else { return true }
        for i in 0..<l.count {
            guard let (t, r) = labelMask(i) else { continue }
            let box = f.cloneRect(f.core.flexed(l.labelTextBox(i)), of: i)
            var v = LoomGlassVibrant(matrix: labelM, mask: (t, f.cloneRect(f.labelRect(r), of: i)), clip: (lens, lensR))
            v.offscreen8 = st.clonesGrouped || MetalGlassVibrant.cloneNeedsOffscreen(box, lens: lens, radius: lensR)
            if !pipelines.vibrant(cb, out, v, canvas: canvas, scale: s, gamma: gamma) { return false }
        }
        if st.p > 0, var lensScene = LoomGlassSegmentedScenes.lens(frame: shape.unflexed, canvas: plan.root.canvas.map { $0 / flex }, scale: s * flex) {
            if let transform = shape.transform { lensScene.shapeTransform = transform }
            lensScene.renderOptions.targetGamma = gamma
            var base = plan
            base.canvas = CGRect(x: plan.canvas.minX / flex, y: plan.canvas.minY / flex, width: plan.canvas.width / flex, height: plan.canvas.height / flex)
            let lensPlan = LoomMetalGlassGroup.plan(lensScene, sharing: base)
            let z = MetalGlassPress.lensSourceSize(lens: lens, scale: s)
            guard pipelines.encode(lensPlan, source: out, out: out, commandBuffer: cb, foregroundAspect: Double(z.width / z.height), layerOpacity: LoomMetalGlassPipelines.layerOpacity(st.p)) else { return false }
        }
        return true
    }

    func program(_ builder: GlassProgramBuilder, frame f: LoomGlassSegmentedFrame, plan: LoomMetalGlassGroup.Plan) -> Bool {
        let masks = f.layout.labels.indices.map { i -> GlassProgramMask? in
            let at = GlassProgramSegmented.labelBaseline(f.layout, index: i)
            return labels.coverage(f.layout.labels[i], origin: CGPoint(x: at.x + f.origin.x, y: at.y + f.origin.y), scale: plan.scene.scale, light: f.dark)
        }
        return builder.segmented(f.core, plan: plan.core, labels: masks)
    }

    static func glows(_ g: MetalGlassPress.State, shape pr: CGRect, map: (CGPoint) -> CGPoint, scale fs: Double, pipelines: LoomMetalGlassPipelines,
                      cb: MTLCommandBuffer, out: MTLTexture, canvas: CGSize, s: Double, gamma: Double, radius: Double? = nil, dark: Bool = false) -> Bool {
        for v in MetalGlassVibrant.glows(g, shape: pr, map: map, scale: fs, radius: radius, dark: dark)
        where !pipelines.vibrant(cb, out, LoomGlassVibrant(v), canvas: canvas, scale: s, gamma: gamma) {
            return false
        }
        return true
    }
}

final class LoomGlassSegmentedControl {
    let output = LoomMetalGlassLayer()
    weak var host: LoomLayer?
    private(set) var model: MetalGlassSegmentedLens
    private(set) var size: MetalGlassSegmentSize
    private(set) var labels: [String]
    var dark = false
    var key = true
    var redraw: (() -> Void)?
    var onPick: ((Int) -> Void)?
    private var link: LoomFrameLink?
    private var targets = LoomMetalGlassTargets()
    private var inFlight = 0
    private var signature: Int?
    var dirty = true
    private var selection: LoomGlassSegmentedSelection
    private(set) var draws = 0
    private(set) var lastSeconds = 0.0
    private(set) var lastGPUSeconds = 0.0
    private(set) var lastCopiedLayers = 0

    init(labels: [String], size: MetalGlassSegmentSize, selected: Int) {
        self.labels = labels
        self.size = size
        model = MetalGlassSegmentedLens(layout: LoomGlassSegmentedText.layout(labels, size: size), selected: selected)
        selection = LoomGlassSegmentedSelection(selected)
        output.anchorPoint = .zero
        output.contentsGravity = .resize
        output.isGeometryFlipped = false
    }

    deinit { link?.invalidate() }

    var layout: MetalGlassSegmentedLayout { model.layout }
    var isBusy: Bool { link != nil || inFlight > 0 }
    var inFlightDraws: Int { inFlight }

    func configure(labels: [String], size: MetalGlassSegmentSize, selected: Int?, dark: Bool, key: Bool) {
        if labels != self.labels || size != self.size {
            self.labels = labels
            self.size = size
            model.setLayout(LoomGlassSegmentedText.layout(labels, size: size), selected: selected ?? model.selected)
            selection = LoomGlassSegmentedSelection(selected)
            dirty = true
        }
        if self.dark != dark || self.key != key {
            self.dark = dark
            self.key = key
            dirty = true
        }
        if let selected, let next = selection.follow(selected, isPressed: model.pressing) {
            model.setSelected(next.index, animated: next.animated, time: receiptTime(), frames: selectionFrames)
            animate()
        }
        dirty = true
    }

    func mount(on layer: LoomLayer) {
        host = layer
        if output.superlayer !== layer || layer.sublayers?.first !== output { layer.insertSublayer(output, at: 0) }
    }

    func unmount() {
        link?.invalidate()
        link = nil
        output.removeFromSuperlayer()
        output.contents = nil
        targets.clear()
        host = nil
    }

    func receiptTime() -> Double {
        if let c = LoomMetalGlass.clock {
            model.frameGrid = LoomMetalGlass.frameGrid
            if model.frameGrid != nil { model.latency.releaseStallFrames = 0 }
            if let v = LoomMetalGlass.platterPressLead { model.platterPressLead = v }
            if let v = LoomMetalGlass.hidStallRepeat { model.hidStallRepeat = v }
            return c()
        }
        model.frameGrid = LoomScreenFrames.shared.frameGrid
        return LoomScreenFrames.shared.hostTime()
    }

    func modelTime() -> Double {
        if let c = LoomMetalGlass.clock { return c() }
        model.frameGrid = LoomScreenFrames.shared.frameGrid
        return LoomScreenFrames.shared.modelTime
    }

    private var selectionFrames: Int? {
        LoomMetalGlass.clock == nil ? model.latency.animatedSelectionFrames : nil
    }

    func press(at p: CGPoint) {
        model.mouseDown(x: Double(p.x), y: Double(p.y), time: receiptTime())
        animate()
    }

    func drag(to p: CGPoint) {
        model.mouseDragged(x: Double(p.x), y: Double(p.y), time: receiptTime())
        animate()
    }

    func release(at p: CGPoint) -> Int? {
        guard model.pressing else { return nil }
        let t = receiptTime()
        model.mouseUp(x: Double(p.x), y: Double(p.y), time: t)
        let index = model.releasedSelection ?? model.selected
        selection.release(index)
        animate()
        return index
    }

    func hover(at p: CGPoint?) {
        let t = receiptTime()
        if let p { if model.pointerMoved(x: Double(p.x), time: t) { animate() } } else if model.pointerExited(time: t) { animate() }
    }

    func select(_ index: Int, animated: Bool) {
        model.setSelected(index, animated: animated, time: receiptTime(), frames: selectionFrames)
        selection.forgetRelease()
        animate()
    }

    func cancel() {
        model.cancel(time: receiptTime())
        animate()
    }

    func animate() {
        dirty = true
        redraw?()
        guard link == nil, !LoomMetalGlass.stills else { return }
        link = LoomScreenFrames.shared.link(maxFps: 0) { [weak self] _ in
            guard let self else { return }
            self.redraw?()
            if !self.model.state(at: self.modelTime()).animating, self.inFlight == 0 {
                self.link?.invalidate()
                self.link = nil
                self.dirty = true
                self.redraw?()
            }
        }
    }

    func localPoint(_ p: CGPoint, hostBounds: CGRect) -> CGPoint {
        let at = LoomGlassSegmentedFrame.origin(of: layout.controlSize, in: CGRect(origin: .zero, size: hostBounds.size))
        return CGPoint(x: p.x - at.x, y: p.y - at.y)
    }

    @available(macOS 10.14, *)
    func draw(root: LoomHostLayer, scale: CGFloat, background: CGColor, space: LoomMetalGlassSpace, skipped: Set<ObjectIdentifier>, still: Bool) -> Bool {
        guard let pipelines = LoomMetalGlassPipelines.shared, let root = root.appKitLayer, let host, host.superlayer != nil, !host.isHidden else {
            output.contents = nil
            return false
        }
        let area = LoomMetalGlassGroup.rootFrame(host, in: root, live: !still)
        guard area.width >= 1, area.height >= 1 else {
            output.contents = nil
            return false
        }
        let t = still ? (LoomMetalGlass.clock?() ?? LoomHostClock.now + 10) : modelTime()
        let f = LoomGlassSegmentedFrame(layout: layout, state: model.state(at: t), dark: dark, key: key,
                                        origin: LoomGlassSegmentedFrame.origin(of: layout.controlSize, in: area))
        let canvas = [Double(root.bounds.width), Double(root.bounds.height)]
        guard let (plan, _) = LoomGlassSegmentedRenderer.shared.plan(f, canvas: canvas, scale: Double(scale), gamma: space.gamma) else { return false }
        var h = Hasher()
        let active = LoomMetalGlassGroup.hashBackdrop(root: root, stop: host, plan: plan, skipped: skipped, into: &h)
        h.combine(space.name)
        h.combine(plan.scene)
        f.hash(into: &h)
        let sig = h.finalize()
        let place = { (control: LoomGlassSegmentedControl, live: Bool) in
            guard let host = control.host else { return }
            if live, let p = host.presentation(), let r = root.presentation() {
                control.place(p.convert(plan.canvas, from: r), on: host, scale: scale)
            } else {
                control.place(host.convert(plan.canvas, from: root), on: host, scale: scale)
            }
        }
        if !still, !active, !dirty, signature == sig, output.contents != nil {
            place(self, true)
            return false
        }
        if !still, inFlight >= 2 { return false }
        let start = LoomHostClock.now
        let limit = LoomLayerCopyLimit(stop: host, skipped: skipped, clip: plan.canvas)
        guard let copy = LoomLayerCopy(root, presentation: !still, limit: limit),
              let backdrop = pipelines.capture(copy, origin: plan.canvas.origin, width: plan.width, height: plan.height, scale: scale,
                                               background: background, space: space.cgSpace, owner: self) else { return false }
        lastCopiedLayers = limit.copied
        guard let target = targets.texture(for: plan, on: pipelines.device, space: space, resetOnResize: false) else { return false }
        let renderer = LoomGlassSegmentedRenderer.shared
        let content: (MTLCommandBuffer, MTLTexture) -> Bool = { cb, out in
            pipelines.drawsGPUI(plan, over: out, commandBuffer: cb) { renderer.program($0, frame: f, plan: plan) }
                || renderer.encode(f, plan: plan, pipelines: pipelines, source: backdrop, out: out, commandBuffer: cb)
        }
        signature = sig
        dirty = false
        if still {
            guard let composite = pipelines.renderControl(plan, backdrop: backdrop, overlay: nil, keepComposite: true, content: content) else { return false }
            let image = LoomShaders.readBack(composite)
            output.contents = space.name == LoomMetalGlassSpace.sRGB.name ? image : image?.copy(colorSpace: space.cgSpace)
        } else {
            let rendered = targets.advance()
            inFlight += 1
            guard pipelines.renderControl(plan, backdrop: backdrop, overlay: target, keepComposite: false, content: content, completion: { [weak self] ok, seconds in
                guard let self else { return }
                self.inFlight -= 1
                self.lastGPUSeconds = seconds
                guard ok, self.host != nil else { return }
                LoomLayerTransaction.still {
                    rendered.present(on: self.output)
                    place(self, true)
                }
            }) != nil else {
                inFlight -= 1
                return false
            }
        }
        draws += 1
        lastSeconds = LoomHostClock.now - start
        if still { place(self, false) }
        return true
    }

    private func place(_ frame: CGRect, on host: LoomLayer, scale: CGFloat) {
        if output.frame != frame { output.frame = frame }
        if output.contentsScale != scale { output.contentsScale = scale }
        if output.superlayer !== host || host.sublayers?.first !== output { host.insertSublayer(output, at: 0) }
    }
}

@available(macOS 10.14, *)
extension LoomMetalGlassPipelines {
    func renderControl(_ plan: LoomMetalGlassGroup.Plan, backdrop: MTLTexture, overlay: MTLTexture?, keepComposite: Bool,
                       content: @escaping (MTLCommandBuffer, MTLTexture) -> Bool, completion: ((Bool, Double) -> Void)? = nil) -> MTLTexture? {
        guard let cb = queue.makeCommandBuffer() else { return nil }
        let w = backdrop.width, h = backdrop.height
        guard let out = keepComposite ? device.makeTexture(descriptor: LoomMetalGlassPipelines.surfaceDescriptor(w, h)) : cached("control.composite", w, h, .bgra8Unorm),
              copy(cb, from: backdrop, to: out), content(cb, out) else { return nil }
        if let overlay, !diff(cb, composite: out, backdrop: backdrop, into: overlay) { return nil }
        if let completion {
            cb.addCompletedHandler { done in
                let ok = done.error == nil
                let seconds = done.loomGPUSeconds
                DispatchQueue.main.async { completion(ok, seconds) }
            }
            submit(cb)
            return out
        }
        finish(cb)
        return cb.error == nil ? out : nil
    }
}
