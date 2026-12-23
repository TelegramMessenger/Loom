import Foundation
import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

final class LoomShaderTexture: LoomShaderAtlas {
    let texture: MTLTexture
    let sampler: MTLSamplerState
    private let reservation: LoomTextureReservation
    var source: CGImage?

    init(texture: MTLTexture, sampler: MTLSamplerState, reservation: LoomTextureReservation) {
        self.texture = texture
        self.sampler = sampler
        self.reservation = reservation
    }
}

final class LoomShaderTextures {
    private final class Slot {
        let spec: LoomShaderTextureSpec
        var texture: LoomShaderTexture?
        var signature: Int?
        var preparing = false
        var requested: Int?
        var revision = 0
        var atlas: (key: Int, layout: LoomGlyphAtlasLayout)?
        var atlasFor: (theme: Int, scale: CGFloat)?
        init(_ spec: LoomShaderTextureSpec) { self.spec = spec }
    }

    let specs: [LoomShaderTextureSpec]
    private let slots: [Slot]
    weak var renderer: Renderer?
    weak var state: LoomShaderTextureConsumer?
    private static let worker = DispatchQueue(label: "loom.shader.textures", qos: .userInitiated)
    private(set) static var atlasResolutions = 0
    private final class SharedTexture {
        weak var texture: LoomShaderTexture?
        init(_ texture: LoomShaderTexture) { self.texture = texture }
    }
    private static var sharedTextures: [Int: SharedTexture] = [:]
    private static var recentMipmapped: [LoomShaderTexture] = []
    private static var sharedLayouts: [Int: LoomGlyphAtlasLayout] = [:]
    private var scheduled = false
    private var cancelFrames: (() -> Void)?

    let capturesElements: Bool
    private(set) static var elementCaptures = 0
    private(set) static var composedCaptures = 0
    private(set) static var captureSeconds = 0.0

    init(_ specs: [LoomShaderTextureSpec], renderer: Renderer, state: LoomShaderTextureConsumer) {
        self.specs = specs
        slots = specs.map(Slot.init)
        capturesElements = specs.contains { spec in
            if case .element = spec.source { return true }
            return false
        }
        if capturesElements { LoomShaderTextures.elementCaptures += 1 }
        self.renderer = renderer
        self.state = state
    }

    deinit {
        cancelFrames?()
        if capturesElements { LoomShaderTextures.elementCaptures -= 1 }
    }

    var bindings: [LoomShaderTexture?] { slots.map(\.texture) }

    func refresh() {
        guard !scheduled else { return }
        #if DEBUG || LOOM_TEST_CLOCK
        if state?.usesManualClock == true { prepare(); return }
        #endif
        if slots.contains(where: Self.awaitsFirstAtlas) { prepare(); return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.prepare()
        }
    }

    private static func awaitsFirstAtlas(_ slot: Slot) -> Bool {
        guard slot.texture == nil, !slot.preparing, case .glyphs = slot.spec.source else { return false }
        return true
    }

    private static func permits(_ element: Element, consumer: Element?) -> Bool {
        if element === consumer || element.style.preventsCapture { return false }
        return element.children.allSatisfy { permits($0, consumer: consumer) }
    }

    private func prepare() {
        guard let state, state.inputs === self, let renderer, renderer.trust == .app, let view = renderer.hostView as? LoomView,
              let device = LoomShaders.shared.device else { return }
        var moving = false
        for slot in slots {
            var signature = Hasher()
            let width: Int, height: Int
            var image: CGImage?
            var source: CALayer?
            var layout: LoomGlyphAtlasLayout?
            var composed: (layer: CALayer, active: Bool)?
            switch slot.spec.source {
            case let .glyphs(spec):
                if slot.atlas == nil || slot.atlasFor?.theme != renderer.themeGeneration || slot.atlasFor?.scale != renderer.scale {
                    let font = renderer.theme.font(spec.font)
                    var key = Hasher()
                    key.combine(spec.glyphs)
                    key.combine(spec.outline)
                    key.combine(font.fontName)
                    key.combine(font.pointSize)
                    key.combine(spec.font.featureSet)
                    key.combine(renderer.scale)
                    let atlasKey = key.finalize()
                    if slot.atlas?.key != atlasKey {
                        if let shared = Self.sharedLayouts[atlasKey] {
                            slot.atlas = (atlasKey, shared)
                        } else {
                            guard let made = spec.outline ? LoomGlyphAtlasLayout(outlines: spec.glyphs, font: font, scale: renderer.scale) : LoomGlyphAtlasLayout(glyphs: spec.glyphs, font: font, scale: renderer.scale) else { clear(slot); continue }
                            if Self.sharedLayouts.count >= 32 { Self.sharedLayouts.removeAll() }
                            Self.sharedLayouts[atlasKey] = made
                            slot.atlas = (atlasKey, made)
                        }
                    }
                    slot.atlasFor = (renderer.themeGeneration, renderer.scale)
                    LoomShaderTextures.atlasResolutions += 1
                }
                guard let atlasKey = slot.atlas?.key, let made = slot.atlas?.layout else { clear(slot); continue }
                layout = made
                width = made.pixelWidth
                height = made.pixelHeight
                signature.combine(atlasKey)
            case let .noise(_, w, h), let .values(_, w, h):
                guard !slot.preparing, slot.signature == nil else { continue }
                width = w
                height = h
            case let .asset(name):
                guard let asset = renderer.theme.images?(name) else { clear(slot); continue }
                width = asset.width
                height = asset.height
                signature.combine(ObjectIdentifier(asset))
                image = asset
            case let .element(id):
                guard let element = view.element(id: id), let layer = element.renderObject as? CALayer,
                      Self.permits(element, consumer: state.consumerElement) else { clear(slot); continue }
                var ancestor: Element? = element
                while let item = ancestor, !item.style.preventsCapture && !item.style.hidden && item !== state.consumerElement { ancestor = item.parent }
                guard ancestor == nil else { clear(slot); continue }
                let w = ceil(layer.bounds.width * renderer.scale), h = ceil(layer.bounds.height * renderer.scale)
                guard let pw = Int(exactly: w), let ph = Int(exactly: h) else { clear(slot); continue }
                width = pw
                height = ph
                var active = false
                var playing = false
                Self.hash(layer, into: &signature, active: &active, playing: &playing)
                if playing { moving = true }
                if active {
                    moving = true
                    signature.combine(view.frameClock?.frameTarget ?? CACurrentMediaTime())
                }
                source = active ? (layer.presentation() ?? layer) : layer
                composed = slot.spec.mipmapped || LoomLayerCopy.filtersAlpha(layer) ? (layer, active) : nil
            }
            signature.combine(width)
            signature.combine(height)
            let key = signature.finalize()
            guard LoomShaderTextureSpec.valid(width, height) else { clear(slot); continue }
            slot.requested = key
            guard !slot.preparing, slot.signature != key else { continue }
            let sharing = layout != nil || (slot.spec.mipmapped && source == nil) ? Self.sharedKey(key, slot.spec) : nil
            if let sharing, let shared = Self.sharedTextures[sharing]?.texture {
                if slot.spec.mipmapped { Self.keepRecent(shared) }
                slot.revision += 1
                slot.signature = key
                slot.texture = shared
                state.inputsChanged()
                continue
            }
            guard let reservation = LoomTextureReservation(width: width, height: height, mipmapped: slot.spec.mipmapped) else { clear(slot); continue }
            var copy: LoomLayerCopy?
            if let composed {
                let start = CACurrentMediaTime()
                guard let made = LoomLayerCopy(composed.layer, presentation: composed.active) else { clear(slot); continue }
                copy = made
                Self.captureSeconds += CACurrentMediaTime() - start
                Self.composedCaptures += 1
            } else if let source {
                guard let ctx = LoomShaderState.context(width, height) else { clear(slot); continue }
                ctx.translateBy(x: 0, y: CGFloat(height))
                ctx.scaleBy(x: renderer.scale, y: -renderer.scale)
                ctx.translateBy(x: -source.bounds.minX, y: -source.bounds.minY)
                source.render(in: ctx)
                guard let capture = ctx.makeImage() else { clear(slot); continue }
                image = capture
            }
            slot.preparing = true
            slot.revision += 1
            let revision = slot.revision
            let frozen = image
            let spec = slot.spec
            let glyphLayout = layout
            let scale = renderer.scale
            let build: () -> LoomShaderTexture? = {
                guard let copy else { return Self.make(spec, image: frozen, layout: glyphLayout, width: width, height: height, device: device, reservation: reservation) }
                defer { LoomElementCapture.releaseRenderer(on: Self.worker) }
                guard let queue = LoomShaders.shared.queue, let sampler = Self.sampler(spec, device: device),
                      let texture = LoomElementCapture.texture(copy, width: width, height: height, scale: scale, mipmapped: spec.mipmapped, device: device, queue: queue) else { return nil }
                return LoomShaderTexture(texture: texture, sampler: sampler, reservation: reservation)
            }
            let finish: (LoomShaderTexture?) -> Void = { [weak self, weak slot] result in
                guard let self, let slot, self.state?.inputs === self else { return }
                slot.preparing = false
                guard slot.revision == revision else { self.refresh(); return }
                slot.signature = key
                slot.texture = result
                if let sharing, let result { Self.share(result, key: sharing) }
                self.state?.inputsChanged()
                if slot.requested != key { self.refresh() }
            }
            #if DEBUG || LOOM_TEST_CLOCK
            if state.usesManualClock { finish(copy == nil ? build() : Self.onWorker(build)); continue }
            #endif
            if glyphLayout != nil || (spec.mipmapped && source == nil), slot.texture == nil { finish(build()); continue }
            Self.worker.async {
                let result = autoreleasepool(invoking: build)
                DispatchQueue.main.async { finish(result) }
            }
        }
        if moving, cancelFrames == nil {
            cancelFrames = view.loomFrames(maxFps: 60) { [weak self] _ in self?.refresh() }
        } else if !moving, let cancelFrames {
            self.cancelFrames = nil
            cancelFrames()
        }
    }

    private static func sharedKey(_ signature: Int, _ spec: LoomShaderTextureSpec) -> Int {
        var h = Hasher()
        h.combine(signature)
        h.combine(spec.wrap)
        h.combine(spec.filter)
        h.combine(spec.mipmapped)
        h.combine(spec.columns)
        h.combine(spec.rows)
        return h.finalize()
    }

    private static func share(_ texture: LoomShaderTexture, key: Int) {
        if sharedTextures.count >= 32 { sharedTextures = sharedTextures.filter { $0.value.texture != nil } }
        sharedTextures[key] = SharedTexture(texture)
        if texture.texture.mipmapLevelCount > 1 { keepRecent(texture) }
    }

    private static func keepRecent(_ texture: LoomShaderTexture) {
        recentMipmapped.removeAll { $0 === texture }
        recentMipmapped.append(texture)
        if recentMipmapped.count > 4 { recentMipmapped.removeFirst(recentMipmapped.count - 4) }
    }

    private func clear(_ slot: Slot) {
        slot.revision += 1
        slot.signature = nil
        slot.requested = nil
        if slot.texture != nil {
            slot.texture = nil
            state?.inputsChanged()
        }
    }

    static func hash(_ layer: CALayer, into h: inout Hasher, active: inout Bool, playing: inout Bool) {
        h.combine(ObjectIdentifier(layer))
        h.combine(layer.shownContents.map(ObjectIdentifier.init))
        h.combine(layer.backgroundColor)
        h.combine(layer.borderColor)
        h.combine(layer.borderWidth)
        h.combine(layer.cornerRadius)
        h.combine(layer.opacity)
        h.combine(layer.isHidden)
        if let loom = layer as? LoomLayer {
            h.combine(loom.owner?.styleStamp)
            if let morphology = loom.surface?.morphology { h.combine(morphology.tint) }
            if loom.modelShadowOpacity > 0 { h.combine(loom.shadowColor) }
            if loom.hostedPlaying { playing = true }
        }
        if let live = layer as? LiveTextLayer { h.combine(live.version) }
        if let path = layer as? CAShapeLayer { h.combine(path.path.map(ObjectIdentifier.init)); h.combine(path.fillColor) }
        if let mask = layer.mask { hash(mask, into: &h, active: &active, playing: &playing) }
        if layer.animationKeys()?.isEmpty == false { active = true }
        for child in layer.sublayers ?? [] {
            h.combine(child.position.x)
            h.combine(child.position.y)
            h.combine(child.bounds.width)
            h.combine(child.bounds.height)
            h.combine(NSValue(caTransform3D: child.transform))
            hash(child, into: &h, active: &active, playing: &playing)
        }
    }

    #if DEBUG || LOOM_TEST_CLOCK
    private static func onWorker(_ build: @escaping () -> LoomShaderTexture?) -> LoomShaderTexture? {
        var result: LoomShaderTexture?
        let done = DispatchSemaphore(value: 0)
        worker.async {
            result = autoreleasepool(invoking: build)
            done.signal()
        }
        done.wait()
        return result
    }
    #endif

    private static func sampler(_ spec: LoomShaderTextureSpec, device: MTLDevice) -> MTLSamplerState? {
        let descriptor = MTLSamplerDescriptor()
        switch spec.wrap {
        case .clamp: descriptor.sAddressMode = .clampToEdge
        case .repeat: descriptor.sAddressMode = .repeat
        case .mirror: descriptor.sAddressMode = .mirrorRepeat
        case .zero: descriptor.sAddressMode = .clampToZero
        }
        descriptor.tAddressMode = descriptor.sAddressMode
        descriptor.minFilter = spec.filter == .nearest ? .nearest : .linear
        descriptor.magFilter = descriptor.minFilter
        if spec.mipmapped { descriptor.mipFilter = .linear }
        return device.makeSamplerState(descriptor: descriptor)
    }

    private static func make(_ spec: LoomShaderTextureSpec, image rawImage: CGImage?, layout: LoomGlyphAtlasLayout?, width: Int, height: Int, device: MTLDevice, reservation: LoomTextureReservation) -> LoomShaderTexture? {
        guard let sampler = sampler(spec, device: device) else { return nil }
        func makeTexture(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: spec.mipmapped)
            d.usage = .shaderRead
            d.storageMode = device.loomUnifiedMemory ? .shared : .managed
            return device.makeTexture(descriptor: d)
        }

        let region = MTLRegionMake2D(0, 0, width, height)
        let texture: MTLTexture
        switch spec.source {
        case let .noise(seed, _, _):
            guard let made = makeTexture(.r8Unorm) else { return nil }
            texture = made
            let bytes = LoomShaderTextureSpec.noise(seed: seed, count: width * height)
            texture.replace(region: region, mipmapLevel: 0, withBytes: bytes, bytesPerRow: width)
        case let .values(numbers, _, _):
            guard let made = makeTexture(.r32Float) else { return nil }
            texture = made
            texture.replace(region: region, mipmapLevel: 0, withBytes: numbers, bytesPerRow: width * MemoryLayout<Float>.stride)
        case .asset, .element, .glyphs:
            guard let image = layout?.render() ?? rawImage, let ctx = LoomShaderState.context(width, height) else { return nil }
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let raster = ctx.makeImage(), let data = raster.dataProvider?.data, CFDataGetLength(data) == raster.bytesPerRow * height,
                  let made = makeTexture(.bgra8Unorm) else { return nil }
            texture = made
            let bytes = Array(data as Data)
            texture.replace(region: region, mipmapLevel: 0, withBytes: bytes, bytesPerRow: raster.bytesPerRow)
        }
        if spec.mipmapped, texture.mipmapLevelCount > 1 {
            guard let queue = LoomShaders.shared.queue, let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return nil }
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
        }
        let result = LoomShaderTexture(texture: texture, sampler: sampler, reservation: reservation)
        if spec.mipmapped { result.source = rawImage }
        result.columns = spec.columns
        result.rows = spec.rows
        if let layout {
            let cells = layout.cells()
            result.glyphCells = cells.byGlyph
            result.orderedCells = cells.ordered
        }
        return result
    }
}

protocol LoomShaderTextureConsumer: AnyObject {
    var inputs: LoomShaderTextures? { get }
    var consumerElement: Element? { get }
    var usesManualClock: Bool { get }
    func inputsChanged()
}

extension LoomShaderState: LoomShaderTextureConsumer {
    var consumerElement: Element? { owner?.owner }

    var usesManualClock: Bool {
        #if DEBUG || LOOM_TEST_CLOCK
        return manualClock != nil
        #else
        return false
        #endif
    }
}

package final class LoomMaterialTextures: LoomShaderTextureConsumer {
    private(set) var inputs: LoomShaderTextures?
    private weak var element: Element?
    private weak var view: LoomView?
    private let changed: () -> Void
    package let value: Value

    package init?(_ value: Value, view: LoomView, element: Element?, changed: @escaping () -> Void) {
        guard view.renderer.trust == .app, let specs = LoomShaderTextureSpec.list(value) else { return nil }
        self.value = value
        self.view = view
        self.element = element
        self.changed = changed
        inputs = LoomShaderTextures(specs, renderer: view.renderer, state: self)
    }

    var consumerElement: Element? { element }

    var usesManualClock: Bool {
        #if DEBUG || LOOM_TEST_CLOCK
        return view?.frameClock?.manual == true
        #else
        return false
        #endif
    }

    func inputsChanged() { changed() }

    package func refresh() { inputs?.refresh() }

    package var textures: [MTLTexture?] { (inputs?.bindings ?? []).map { $0?.texture } }

    package var samplers: [MTLSamplerState?] { (inputs?.bindings ?? []).map { $0?.sampler } }
}

extension LoomShaderChain {
    static func drawInstances(_ buffer: MTLCommandBuffer, _ pipeline: MTLRenderPipelineState, into target: MTLTexture, uniforms: [Float], data: [Float], count: Int, inputs: [LoomShaderTexture?]) -> Bool {
        let shaders = LoomShaders.shared
        guard let device = shaders.device else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        defer { encoder.endEncoding() }
        guard count > 0 else { return true }
        let length = data.count * MemoryLayout<Float>.size
        guard length > 0, let instances = device.makeBuffer(bytes: data, length: length, options: device.loomUnifiedMemory ? .storageModeShared : .storageModeManaged) else { return false }
        var values = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&values, length: values.count * MemoryLayout<Float>.size, index: 0)
        encoder.setVertexBuffer(instances, offset: 0, index: 1)
        encoder.setFragmentBytes(&values, length: values.count * MemoryLayout<Float>.size, index: 0)
        for index in 0..<2 {
            let input = index < inputs.count ? inputs[index] : nil
            encoder.setFragmentTexture(input?.texture ?? shaders.placeholder, index: 1 + index)
            encoder.setFragmentSamplerState(input?.sampler ?? shaders.defaultSampler, index: index)
        }
        encoder.setFragmentTexture(shaders.placeholder, index: 3)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        return true
    }
}
