import Foundation

public struct GlassProgramSegmented {
    public static let platterPad: Double = 12
    public static let lensPad: Double = 4

    public var layout: MetalGlassSegmentedLayout
    public var state: MetalGlassSegmentedLens.State
    public var dark: Bool
    public var key: Bool
    public var origin: CGPoint

    public init(layout: MetalGlassSegmentedLayout, state: MetalGlassSegmentedLens.State, dark: Bool, key: Bool, origin: CGPoint) {
        self.layout = layout
        self.state = state
        self.dark = dark
        self.key = key
        self.origin = origin
    }

    public var pillOffset: Double { dark ? 0.08 : -0.08 }
    public var labelOffset: Double { dark ? (key ? 0.95 : 0.2) : (key ? -1 : -0.3) }

    public static func labelBaseline(_ layout: MetalGlassSegmentedLayout, index: Int) -> CGPoint {
        let box = layout.labelTextBox(index)
        return CGPoint(x: box.minX + 1, y: box.minY + 10.75)
    }

    public func flexed(_ p: CGPoint) -> CGPoint {
        let size = layout.controlSize
        let fs = state.platter.scale
        let cc = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        return CGPoint(x: cc.x + fs * (p.x - size.width / 2), y: cc.y + fs * (p.y - size.height / 2))
    }

    public func flexed(_ r: CGRect) -> CGRect {
        let a = flexed(r.origin)
        return CGRect(x: a.x, y: a.y, width: r.width * state.platter.scale, height: r.height * state.platter.scale)
    }

    public func plan(canvas: [Double], scale: Double, gamma: Double) -> (plan: MetalGlassPlan, platter: MetalGlassScene)? {
        guard let base = MetalGlassControlScenes.platter(layout.size, dark: dark, key: key) else { return nil }
        return plan(platter: base, canvas: canvas, scale: scale, gamma: gamma)
    }

    public func plan(platter base: MetalGlassScene, canvas: [Double], scale: Double, gamma: Double) -> (plan: MetalGlassPlan, platter: MetalGlassScene)? {
        var platter = base
        let size = layout.controlSize
        let pr = flexed(CGRect(origin: .zero, size: size))
        platter.canvas = canvas
        platter.scale = scale
        platter.elements[0].frame = [Double(pr.minX), Double(pr.minY), Double(pr.width), Double(pr.height)]
        platter.elements[0].cornerRadius = Double(pr.height) / 2
        platter.renderOptions.targetGamma = gamma
        let edge = MetalGlassRecipe.edgeHighlight(scale: scale)
        platter.inputs.numbers["KeyFillHighlightHeight"] = edge
        platter.inputs.numbers["KeyFillHighlightEffectOffset"] = -edge
        if scale > 2 { platter.inputs.numbers["KeyFillHighlightColorBias"] = (platter.inputs.numbers["KeyFillHighlightColorBias"] ?? 0) * 1.2 }
        var fixed = platter
        let rest = CGRect(origin: origin, size: size)
        fixed.elements[0].frame = [Double(rest.minX), Double(rest.minY), Double(rest.width), Double(rest.height)]
        guard let shared = MetalGlassPlan(scene: fixed, pad: GlassProgramSegmented.platterPad) else { return nil }
        return (shared.sharing(platter), platter)
    }
}

extension GlassProgramBuilder {
    @discardableResult
    public func segmented(_ f: GlassProgramSegmented, plan: MetalGlassPlan, labels: [GlassProgramMask?]) -> Bool {
        let l = f.layout, st = f.state
        let scene = plan.root
        let s = scene.scale, gamma = scene.renderOptions.targetGamma
        let o = f.origin
        let canvas = CGSize(width: scene.canvas[0], height: scene.canvas[1])
        let size = l.controlSize
        let fs = st.platter.scale
        let pr = f.flexed(CGRect(origin: .zero, size: size))
        let lens = f.flexed(st.rect)
        let lensR = Double(lens.height) / 2
        let ss = st.lensScale
        let stretched = abs(ss.width - 1) > 1e-5 || abs(ss.height - 1) > 1e-5
        let lensLocal = stretched ? CGRect(x: lens.minX, y: lens.minY, width: lens.width / ss.width, height: lens.height / ss.height) : lens
        let labelM = MetalGlassVibrant.offset(f.labelOffset)
        let lk = fs
        let lensK = CGRect(x: lensLocal.minX / lk, y: lensLocal.minY / lk, width: lensLocal.width / lk, height: lensLocal.height / lk)
        let ax = (o.x.rounded(.down) + o.x + size.width) / 2
        func label(_ i: Int, content: Bool) -> GlassProgramMask? {
            guard i < labels.count, var mask = labels[i] else { return nil }
            let r = mask.rect
            let m = f.flexed(CGRect(x: r.minX - o.x, y: r.minY - o.y, width: r.width, height: r.height))
            mask.rect = content ? CGRect(x: ax + fs * (r.minX - ax), y: m.minY, width: m.width, height: m.height) : m
            return mask
        }
        func put(_ v: MetalGlassVibrant, _ mask: GlassProgramMask? = nil) -> Bool {
            vibrant(v, mask: mask, canvas: canvas, scale: s, gamma: gamma)
        }
        func displace(_ builder: GlassProgramBuilder) -> Bool {
            guard st.lifted && st.p > 0,
                  var ds = MetalGlassControlScenes.lens(frame: lensK, canvas: [Double(canvas.width / lk), Double(canvas.height / lk)], scale: s * lk) else { return true }
            ds.elements[0].gradientOvalization = 0.5
            if stretched { ds.shapeTransform = [Double(lens.minX / lk), Double(lens.minY / lk), Double(ss.width), Double(ss.height)] }
            return builder.displacement(plan: plan, lensScene: ds, lens: lens, height: l.size.displacementHeight,
                                        amount: Float(9 * st.p * s * lk), flex: Float(lk))
        }
        let platter = glass(GlassProgramGlass(plan: plan)) { builder in
            guard displace(builder) else { return false }
            let pill = st.lifted ? MetalGlassVibrant.layerOpacity(1 - st.p) : 1
            if pill > 0 {
                for _ in 0..<max(1, st.pillLayers) {
                    if !put(MetalGlassVibrant(matrix: MetalGlassVibrant.offset(f.pillOffset), opacity: pill, shape: (lens, lensR),
                                              clip: (pr, Double(pr.height) / 2))) { return false }
                }
            }
            if !st.lifted, l.count > st.selected, let m = label(st.selected, content: true), !put(MetalGlassVibrant(matrix: labelM), m) { return false }
            for i in 0..<l.count {
                guard let m = label(i, content: true) else { continue }
                if !put(MetalGlassVibrant(matrix: labelM, knock: (lens, lensR), offscreen8: true), m) { return false }
            }
            for v in MetalGlassVibrant.glows(st.platter, shape: pr, map: { f.flexed($0) }, scale: fs, dark: f.dark) {
                if !put(v) { return false }
            }
            return true
        }
        guard platter else { return false }
        guard st.lifted else { return true }
        let k = st.labelScale
        for i in 0..<l.count {
            guard var m = label(i, content: false) else { continue }
            let c = f.flexed(l.cloneAnchor(i))
            let r = m.rect
            m.rect = CGRect(x: c.x + k * (r.minX - c.x), y: c.y + k * (r.minY - c.y), width: r.width * k, height: r.height * k)
            let tb = f.flexed(l.labelTextBox(i))
            let box = CGRect(x: c.x + k * (tb.minX - c.x), y: c.y + k * (tb.minY - c.y), width: tb.width * k, height: tb.height * k)
            let off = st.clonesGrouped || MetalGlassVibrant.cloneNeedsOffscreen(box, lens: lens, radius: lensR)
            if !put(MetalGlassVibrant(matrix: labelM, clip: (lens, lensR), offscreen8: off), m) { return false }
        }
        if st.p > 0, var lensScene = MetalGlassControlScenes.lens(frame: lensK, canvas: scene.canvas.map { $0 / lk }, scale: s * lk) {
            if stretched { lensScene.shapeTransform = [Double(lens.minX / lk), Double(lens.minY / lk), Double(ss.width), Double(ss.height)] }
            lensScene.renderOptions.targetGamma = gamma
            var base = plan
            base.canvas = plan.canvas.map { $0 / lk }
            let z = MetalGlassPress.lensSourceSize(lens: lens, scale: s)
            return glass(GlassProgramGlass(plan: base.sharing(lensScene), foregroundAspect: Double(z.width / z.height),
                                           opacity: MetalGlassVibrant.layerOpacity(st.p)))
        }
        return true
    }

    private func displacement(plan: MetalGlassPlan, lensScene: MetalGlassScene, lens: CGRect, height: Double, amount: Float, flex: Float) -> Bool {
        let s = plan.root.scale
        guard let area = box(lens, scale: s) else { return true }
        var platter = plan.root
        platter.originPx = [Double(frame.originPixels[0]), Double(frame.originPixels[1])]
        var ds = lensScene
        ds.originPx = platter.originPx
        let clip = texture(area.width, area.height, .rgba8Unorm)
        let platterU = GlassProgramBuilder.padded(MetalGlassPacker.pack(scene: platter, capture: plan.pyramid.geometry), 332)
        let lensU = GlassProgramBuilder.padded(MetalGlassPacker.pack(scene: ds, capture: plan.pyramid.geometry), 332)
        draw(.controls, .clipFrag, controlBindings(.frame, uniforms: platterU, params: controlParameters(target: area)), .texture(clip, mip: 0), area: nil)
        var d = [Float](repeating: 0, count: 23)
        d[0] = Float(lens.minX * s)
        d[1] = Float(lens.minY * s)
        d[2] = Float(lens.maxX * s)
        d[3] = Float(lens.maxY * s)
        d[4] = Float(height)
        d[5] = amount
        d[6] = flex
        d[22] = Float(s)
        draw(.controls, .displaceFrag, controlBindings(.frame, uniforms: lensU, params: controlParameters(d, aux: area), aux: .texture(clip)), .frame, area: area)
        return true
    }

    @discardableResult
    public func lens(rect: CGRect, canvas: [Double], scale: Double, progress: Double, dark: Bool, plan: MetalGlassPlan) -> Bool {
        let size = CGSize(width: canvas[0], height: canvas[1])
        if progress < 1, !vibrant(MetalGlassVibrant(matrix: MetalGlassVibrant.offset(dark ? 0.08 : -0.08), opacity: 1 - progress,
                                                    shape: (rect, Double(rect.height) / 2)), canvas: size, scale: scale, gamma: 2.2) { return false }
        guard progress > 0.001 else { return true }
        let z = MetalGlassPress.lensSourceSize(lens: rect, scale: scale)
        return glass(GlassProgramGlass(plan: plan, foregroundAspect: Double(z.width / z.height), opacity: progress))
    }

    public static func lensPlan(rect: CGRect, canvas: [Double], scale: Double) -> MetalGlassPlan? {
        guard var lens = MetalGlassControlScenes.lens(frame: rect, canvas: canvas, scale: scale) else { return nil }
        lens.renderOptions.targetGamma = 2.2
        return MetalGlassPlan(scene: lens, pad: GlassProgramSegmented.lensPad)
    }
}
