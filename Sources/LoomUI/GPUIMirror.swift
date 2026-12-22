#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit
import AVFoundation

struct GPUIMirrorFrame {
    let data: Data
    let natives: [CGRect]
    let animates: Bool
}

final class GPUIMirror {
    struct Statistics: Equatable {
        var visited = 0
        var drawn = 0
        var skipped = 0
        var unsupported = 0
        var reused = 0
        var walkSeconds = 0.0
        var uploadSeconds = 0.0
    }

    private static let logs = ProcessInfo.processInfo.environment["LOOM_GPUI_STATS"] == "1"
    static var makeHook: () -> GPUIMirrorHook? = {
        (NSClassFromString("LoomGPUIMirrorShapes") as? NSObject.Type)?.init() as? GPUIMirrorHook
    }
    static var nativeClasses: [AnyClass] = [
        CAMetalLayer.self, AVPlayerLayer.self, AVSampleBufferDisplayLayer.self, AVCaptureVideoPreviewLayer.self, CAEmitterLayer.self, NSText.self,
    ] + ["CAOpenGLLayer", "CALayerHost", "WKWebView", "NSTextInsertionIndicator"].compactMap { NSClassFromString($0) }
    static var materialClasses: [AnyClass] = [NSVisualEffectView.self, LoomGlassLayer.self]
        + ["NSGlassEffectView"].compactMap { NSClassFromString($0) }

    private static let backdropClass: AnyClass? = NSClassFromString("CABackdropLayer")

    let resources = GPUIMirrorResources()
    var hook: GPUIMirrorHook?
    private(set) var time = 0.0
    private(set) var scale: CGFloat = 1
    private(set) var statistics = Statistics()
    private(set) var items: [GPUIItem] = []
    private var natives: [CGRect] = []
    private var animates = false
    private var sequence: UInt64 = 0
    private var delay = 0.0
    private var onlyChild: [ObjectIdentifier: CALayer?] = [:]
    private var kinds: [ObjectIdentifier: GPUIMirrorKind] = [:]
    private var colors: [ObjectIdentifier: (CGColor, UInt32)] = [:]
    private let encoder = GPUIDisplayEncoder()
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    var incremental = true
    var cache: [ObjectIdentifier: GPUIMirrorCacheEntry] = [:]
    var seen: Set<ObjectIdentifier> = []
    private var previousItems: [GPUIItem] = []
    private var previousNatives: [CGRect] = []
    private var encoded = false

    init() { hook = Self.makeHook() }

    func reset() {
        resources.reset()
        cache.removeAll(keepingCapacity: true)
        seen.removeAll(keepingCapacity: true)
        previousItems = []
        previousNatives = []
        encoded = false
    }

    func frame(root: CALayer, size: CGSize, scale: CGFloat, time: Double) -> GPUIMirrorFrame {
        let result = frame(root: root, size: size, scale: scale, time: time, sink: encoder)
        return GPUIMirrorFrame(data: encoder.data, natives: result.natives, animates: result.animates)
    }

    func frame(root: CALayer, size: CGSize, scale: CGFloat, time: Double, sink: GPUIDisplaySink) -> (natives: [CGRect], animates: Bool) {
        let started = CACurrentMediaTime()
        self.time = time
        self.scale = max(1, scale)
        sequence += 1
        statistics = Statistics()
        previousItems = items
        previousNatives = natives
        items.removeAll(keepingCapacity: true)
        natives.removeAll(keepingCapacity: true)
        animates = false
        delay = 0
        onlyChild.removeAll(keepingCapacity: true)
        seen.removeAll(keepingCapacity: true)
        if colors.count > 4096 { colors.removeAll(keepingCapacity: true) }
        if resources.hasPendingWork { cache.removeAll(keepingCapacity: true) }
        resources.beginFrame()
        walkRoot(root, size: size)
        if incremental {
            cache = cache.filter { seen.contains($0.key) }
        } else {
            cache.removeAll(keepingCapacity: true)
        }
        let walked = CACurrentMediaTime()
        if incremental, encoded, sink === encoder, items == previousItems, natives == previousNatives, !resources.pendingSinkWork {
            resources.release(in: sink)
            encoder.retime(sequence: sequence, time: time)
        } else {
            sink.begin(sequence: sequence, time: time)
            resources.register(in: sink)
            for item in items { sink.draw(item) }
            resources.release(in: sink)
            sink.end()
            encoded = sink === encoder
        }
        statistics.walkSeconds = walked - started
        statistics.uploadSeconds = CACurrentMediaTime() - walked
        if Self.logs, sequence == 1 || sequence % 60 == 0 {
            NSLog("Loom GPUI mirror frame %llu: visited %d drawn %d skipped %d unsupported %d items %d images %d walk %.3f ms encode %.3f ms", sequence,
                  statistics.visited, statistics.drawn, statistics.skipped, statistics.unsupported, items.count, resources.imageCount,
                  statistics.walkSeconds * 1000, statistics.uploadSeconds * 1000)
        }
        return (natives, animates || resources.hasPendingWork)
    }

    private func walkRoot(_ root: CALayer, size: CGSize) {
        let shown = displayed(root)
        let bounds = shown.bounds
        let flipped = root.contentsAreFlipped()
        let local = flipped
            ? CGAffineTransform(translationX: -bounds.origin.x, y: -bounds.origin.y)
            : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -bounds.origin.x, ty: bounds.origin.y + bounds.size.height)
        let space = GPUIMirrorSpace(local: local, clip: CGRect(origin: .zero, size: size), flipped: flipped)
        let kind = kind(of: root)
        let node = GPUIMirrorNode(layer: root, shown: shown, kind: kind, space: space, bounds: bounds)
        let mark = items.count
        let nativeMark = natives.count
        if replay(root, shown: shown, kind: kind, space: space, opacity: 1, parent: nil) { return }
        let first = natives.count
        paint(node)
        if natives.count > first {
            let inverse = local.inverted()
            natives = natives.map { $0.applying(inverse) }
        }
        remember(root, shown: shown, kind: kind, space: space, opacity: 1, mark: mark, nativeMark: nativeMark,
                 visitedMark: 0, drawnMark: 0, skippedMark: 0, unsupportedMark: 0, skipped: false)
    }

    func kind(of layer: CALayer) -> GPUIMirrorKind {
        let known = classified(type(of: layer))
        guard known == .plain else { return known }
        if layer is LoomGlassHostLayer {
            return (layer.superlayer as? LoomLayer)?.surface?.hostedGlass?.layer === layer ? .material : .plain
        }
        if let delegate = layer.delegate {
            let owner = classified(type(of: delegate))
            if owner != .plain { return owner }
        }
        return layer.backgroundFilters?.isEmpty ?? true ? .plain : .material
    }

    private func classified(_ type: AnyClass) -> GPUIMirrorKind {
        let key = ObjectIdentifier(type)
        if let kind = kinds[key] { return kind }
        let kind: GPUIMirrorKind
        if let backdrop = Self.backdropClass, type.isSubclass(of: backdrop) { kind = .backdrop }
        else if Self.nativeClasses.contains(where: { type.isSubclass(of: $0) }) { kind = .native }
        else if Self.materialClasses.contains(where: { type.isSubclass(of: $0) }) { kind = .material }
        else if type.isSubclass(of: CAShapeLayer.self) { kind = .shape }
        else if type.isSubclass(of: CAGradientLayer.self) { kind = .gradient }
        else if type.isSubclass(of: CAReplicatorLayer.self) { kind = .replicator }
        else if type.isSubclass(of: CAEmitterLayer.self) { kind = .emitter }
        else if type.isSubclass(of: CATransformLayer.self) { kind = .transform }
        else { kind = .plain }
        kinds[key] = kind
        return kind
    }

    func displayed(_ layer: CALayer) -> CALayer {
        guard let keys = layer.animationKeys(), !keys.isEmpty else { return layer }
        animates = true
        if delay != 0 || layer is CAShapeLayer, let delayed = hook?.shown(layer, delay: delay, in: self) { return delayed }
        return layer.presentation() ?? layer
    }

    func color(_ color: CGColor?) -> UInt32 {
        guard let color else { return 0 }
        let key = ObjectIdentifier(color)
        if let known = colors[key] { return known.1 }
        var packed: UInt32 = 0
        if color.pattern == nil, let channels = color.converted(to: Self.sRGB, intent: .defaultIntent, options: nil)?.components, channels.count == 4 {
            for channel in channels {
                packed = packed << 8 | UInt32((max(0, min(1, channel.isFinite ? channel : 0)) * 255).rounded())
            }
        }
        if packed & 0xFF == 0 { packed = 0 }
        colors[key] = (color, packed)
        return packed
    }

    func emit(_ item: GPUIItem) { items.append(item) }

    func recolor(from index: Int, _ convert: (UInt32) -> UInt32) {
        for position in items.indices.dropFirst(index) {
            switch items[position] {
            case var .quad(quad):
                quad.fill = convert(quad.fill)
                quad.border = convert(quad.border)
                quad.shadow.color = convert(quad.shadow.color)
                items[position] = .quad(quad)
            case var .gradient(gradient):
                for stop in gradient.stops.indices { gradient.stops[stop].color = convert(gradient.stops[stop].color) }
                items[position] = .gradient(gradient)
            case var .path(path):
                path.color = convert(path.color)
                items[position] = .path(path)
            default:
                break
            }
        }
    }

    func withLocalSpace(_ node: GPUIMirrorNode, _ draw: (GPUIMirrorNode) -> Void) {
        let transform = node.space.local
        guard abs(transform.a * transform.d - transform.b * transform.c) > 1e-9 else { return }
        var inner = node
        inner.space.local = .identity
        inner.space.flipped = true
        inner.space.projection = nil
        inner.space.surface = transform.concatenating(node.space.surface)
        inner.space.clip = node.space.clip.applying(transform.inverted())
        scoped(.pushTransform(transform), .popTransform) { draw(inner) }
    }

    func scoped(_ push: GPUIItem, _ pop: GPUIItem, _ draw: () -> Void) {
        let mark = items.count
        items.append(push)
        draw()
        if items.count == mark + 1 { items.removeLast() } else { items.append(pop) }
    }

    func children(of node: GPUIMirrorNode, transform: CATransform3D = CATransform3DIdentity, opacity: Float = 1, delay: Double = 0) {
        guard let sublayers = node.layer.sublayers, !sublayers.isEmpty, opacity > 0 else { return }
        let saved = self.delay
        self.delay += delay
        defer { self.delay = saved }
        var space = node.space
        if !CATransform3DIsIdentity(transform) {
            let anchor = node.shown.anchorPoint
            let x = node.bounds.origin.x + anchor.x * node.bounds.size.width, y = node.bounds.origin.y + anchor.y * node.bounds.size.height
            let around = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), transform), CATransform3DMakeTranslation(x, y, 0))
            space.local = GPUIMirrorSpace.flattened(around, around: CGPoint(x: node.bounds.midX, y: node.bounds.midY)).concatenating(space.local)
        }
        grouped(opacity) {
            var ordered = sublayers
            if !onlyChild.isEmpty, let child = onlyChild[ObjectIdentifier(node.layer)] {
                ordered = sublayers.filter { $0 === child }
            } else if sublayers.contains(where: { $0.zPosition != 0 }) {
                ordered = sublayers.enumerated().sorted {
                    ($0.element.zPosition, $0.offset) < ($1.element.zPosition, $1.offset)
                }.map(\.element)
            }
            for sublayer in ordered { visit(sublayer, parent: node.shown, space: space) }
        }
    }

    private func grouped(_ opacity: Float, _ draw: () -> Void) {
        guard opacity < 1 else { return draw() }
        let mark = items.count
        items.append(.pushOpacity(opacity))
        draw()
        if items.count == mark + 1 {
            items.removeLast()
        } else if items.count == mark + 2, let faded = Self.faded(items[mark + 1], opacity) {
            items.removeLast()
            items[mark] = faded
        } else if let resource = Self.sliced(items[(mark + 1)...]) {
            items.remove(at: mark)
            for index in mark ..< items.count {
                if case var .image(image) = items[index], image.resource == resource {
                    image.opacity *= opacity
                    items[index] = .image(image)
                }
            }
        } else {
            items.append(.popOpacity)
        }
    }

    private static func sliced(_ items: ArraySlice<GPUIItem>) -> GPUIResource? {
        guard items.count <= 9, case let .image(first)? = items.first, first.source.width < 1 || first.source.height < 1 else { return nil }
        for (index, item) in items.enumerated() {
            guard case let .image(image) = item, image.resource == first.resource else { return nil }
            for case let .image(other) in items.dropFirst(index + 1) where image.rect.insetBy(dx: 0.01, dy: 0.01).intersects(other.rect) { return nil }
        }
        return first.resource
    }

    static func faded(_ item: GPUIItem, _ opacity: Float) -> GPUIItem? {
        switch item {
        case var .quad(quad):
            let parts = [quad.fill, quad.borderWidth > 0 ? quad.border : 0, quad.shadow.color].filter { $0 & 0xFF != 0 }
            guard parts.count < 2 else { return nil }
            quad.fill = GPUIColor.faded(quad.fill, opacity)
            quad.border = GPUIColor.faded(quad.border, opacity)
            quad.shadow.color = GPUIColor.faded(quad.shadow.color, opacity)
            return .quad(quad)
        case var .image(image):
            image.opacity *= opacity
            return .image(image)
        case var .path(path):
            path.color = GPUIColor.faded(path.color, opacity)
            return .path(path)
        case var .gradient(gradient):
            for index in gradient.stops.indices { gradient.stops[index].color = GPUIColor.faded(gradient.stops[index].color, opacity) }
            return .gradient(gradient)
        default:
            return nil
        }
    }

    func visit(_ layer: CALayer, parent: CALayer, space: GPUIMirrorSpace) {
        guard !layer.isHidden else { return }
        statistics.visited += 1
        let shown = displayed(layer)
        let kind = kind(of: layer)
        guard kind != .backdrop else { return }
        let opacity = shown.opacity * blendOpacity(layer)
        guard opacity > 0.001 else { return }
        let placed = space.child(shown, of: parent)
        guard !placed.facesAway else { return }
        let bounds = shown.bounds
        var node = GPUIMirrorNode(layer: layer, shown: shown, kind: kind, space: placed.space, bounds: bounds)
        let rect = node.rect
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite, rect.size.height.isFinite else { return }
        let mark = items.count
        let nativeMark = natives.count
        let visitedMark = statistics.visited
        let drawnMark = statistics.drawn
        let skippedMark = statistics.skipped
        let unsupportedMark = statistics.unsupported
        if replay(layer, shown: shown, kind: kind, space: placed.space, opacity: opacity, parent: parent) { return }
        if !rect.intersects(space.clip) {
            let shadow = shown.shadowOpacity > 0
            if shown.masksToBounds || node.kind == .native || (!shadow && !node.kind.isSpecial && layer.sublayers == nil && !contentsOverflow(node)) {
                statistics.skipped += 1
                remember(layer, shown: shown, kind: kind, space: placed.space, opacity: opacity, mark: mark, nativeMark: nativeMark,
                         visitedMark: visitedMark, drawnMark: drawnMark, skippedMark: skippedMark, unsupportedMark: unsupportedMark, skipped: true)
                return
            }
        }
        if node.kind == .transform {
            grouped(opacity) { children(of: node) }
            remember(layer, shown: shown, kind: kind, space: placed.space, opacity: opacity, mark: mark, nativeMark: nativeMark,
                     visitedMark: visitedMark, drawnMark: drawnMark, skippedMark: skippedMark, unsupportedMark: unsupportedMark, skipped: false)
            return
        }
        guard needsPush(node) else {
            masked(node, opacity: opacity)
            remember(layer, shown: shown, kind: kind, space: placed.space, opacity: opacity, mark: mark, nativeMark: nativeMark,
                     visitedMark: visitedMark, drawnMark: drawnMark, skippedMark: skippedMark, unsupportedMark: unsupportedMark, skipped: false)
            return
        }
        guard let pushed = node.space.pushed() else { return }
        node.space = pushed.space
        scoped(.pushTransform(pushed.transform), .popTransform) { masked(node, opacity: opacity) }
        remember(layer, shown: shown, kind: kind, space: placed.space, opacity: opacity, mark: mark, nativeMark: nativeMark,
                 visitedMark: visitedMark, drawnMark: drawnMark, skippedMark: skippedMark, unsupportedMark: unsupportedMark, skipped: false)
    }

    private func replay(_ layer: CALayer, shown: CALayer, kind: GPUIMirrorKind, space: GPUIMirrorSpace, opacity: Float, parent: CALayer?) -> Bool {
        guard incremental else { return false }
        let id = ObjectIdentifier(layer)
        seen.insert(id)
        guard let entry = cache[id] else { return false }
        let stamp = capture(layer, shown: shown, kind: kind)
        guard stamp == entry.stamp, opacity == entry.opacity, delay == entry.delay, scale == entry.scale else { return false }
        let nested = signature(of: layer)
        guard nested.hash == entry.signature else { return false }
        if nested.animated, time != entry.time { return false }
        let key = GPUIMirrorSpaceKey(space)
        var dx: CGFloat = 0, dy: CGFloat = 0
        if key != entry.space {
            guard let shift = translation(from: entry.space, to: key) else { return false }
            dx = shift.x
            dy = shift.y
            let node = GPUIMirrorNode(layer: layer, shown: shown, kind: kind, space: space, bounds: shown.bounds)
            let shadow = shown.shadowOpacity > 0 ? shown.shadowRadius * space.scale : 0
            if entry.skipped {
                guard !node.rect.intersects(space.clip) else { return false }
            } else if entry.space.clip == space.clip {
                let oldRect = node.rect.offsetBy(dx: -dx, dy: -dy)
                guard fullyInside(oldRect, clip: entry.space.clip, shadow: shadow),
                      fullyInside(node.rect, clip: space.clip, shadow: shadow) else { return false }
            }
        }
        if entry.skipped {
            statistics.skipped += 1
            statistics.reused += 1
            markSeen(layer)
            return true
        }
        if dx != 0 || dy != 0 {
            items.append(contentsOf: entry.items.map { $0.translated(dx: dx, dy: dy) })
            natives.append(contentsOf: entry.natives.map { $0.offsetBy(dx: dx, dy: dy) })
        } else {
            items.append(contentsOf: entry.items)
            natives.append(contentsOf: entry.natives)
        }
        resources.keep(entry.handles)
        statistics.visited += max(0, entry.visited - 1)
        statistics.drawn += entry.drawn
        statistics.skipped += entry.skippedCount
        statistics.unsupported += entry.unsupported
        statistics.reused += 1
        if entry.animates { animates = true }
        markSeen(layer)
        _ = parent
        return true
    }

    private func markSeen(_ layer: CALayer) {
        seen.insert(ObjectIdentifier(layer))
        if let mask = layer.mask { markSeen(mask) }
        for child in layer.sublayers ?? [] { markSeen(child) }
    }

    private func remember(_ layer: CALayer, shown: CALayer, kind: GPUIMirrorKind, space: GPUIMirrorSpace, opacity: Float,
                          mark: Int, nativeMark: Int, visitedMark: Int, drawnMark: Int, skippedMark: Int, unsupportedMark: Int, skipped: Bool) {
        guard incremental else { return }
        let id = ObjectIdentifier(layer)
        seen.insert(id)
        let entry = cache[id] ?? GPUIMirrorCacheEntry()
        let nested = signature(of: layer)
        entry.stamp = capture(layer, shown: shown, kind: kind)
        entry.signature = nested.hash
        entry.space = GPUIMirrorSpaceKey(space)
        entry.opacity = opacity
        entry.delay = delay
        entry.scale = scale
        entry.time = time
        entry.animated = nested.animated
        entry.skipped = skipped
        entry.items = Array(items.dropFirst(mark))
        entry.natives = Array(natives.dropFirst(nativeMark))
        entry.handles = entry.items.flatMap(\.handles)
        entry.visited = max(1, statistics.visited - visitedMark + 1)
        entry.drawn = statistics.drawn - drawnMark
        entry.skippedCount = statistics.skipped - skippedMark
        entry.unsupported = statistics.unsupported - unsupportedMark
        entry.animates = animates
        cache[id] = entry
    }

    private func blendOpacity(_ layer: CALayer) -> Float {
        guard let filter = layer.compositingFilter else { return 1 }
        let name = (filter as? String) ?? (filter as? CIFilter)?.name ?? ""
        if name == "softLightBlendMode" || name == "CISoftLightBlendMode" { return 1 - backdropLevel(layer) }
        if name.lowercased().contains("out") {
            statistics.unsupported += 1
            return 0
        }
        return 1
    }

    private func backdropLevel(_ layer: CALayer) -> Float {
        guard let parent = layer.superlayer else { return 0.65 }
        if let contents = parent.contents, CFGetTypeID(contents as AnyObject) == CGImage.typeID {
            return resources.level(contents as! CGImage)
        }
        let gradient = parent.sublayers?.lazy.compactMap { $0 as? CAGradientLayer }.first
        let fills = (gradient?.colors ?? []).map { color(($0 as! CGColor)) } + [color(parent.backgroundColor)].filter { $0 != 0 }
        guard !fills.isEmpty else { return 0.65 }
        return fills.reduce(0) { $0 + Float(($1 >> 24) + ($1 >> 16 & 0xFF) + ($1 >> 8 & 0xFF)) / 765 } / Float(fills.count)
    }

    private func needsPush(_ node: GPUIMirrorNode) -> Bool {
        let upright = node.space.upright
        guard GPUIMirrorSpace.isAligned(upright) else { return true }
        guard abs(upright.a - upright.d) > 1e-6 * upright.a else { return false }
        return node.shown.cornerRadius > 0 || node.shown.borderWidth > 0 || node.shown.shadowOpacity > 0
    }

    private func masked(_ node: GPUIMirrorNode, opacity: Float) {
        guard node.kind != .native, let mask = node.layer.mask, kind(of: mask) != .native else {
            grouped(opacity) { paint(node) }
            return
        }
        guard !mask.isHidden else { return }
        if let clip = hook?.clip(mask, of: node, in: self) ?? plainClip(mask, of: node) {
            var inner = node
            inner.space.clip = node.space.clip.intersection(clip.rect)
            guard !inner.space.clip.isEmpty else { return }
            grouped(opacity) { scoped(.pushClip(clip.rect, clip.radii), .popClip) { paint(inner) } }
            return
        }
        let mark = items.count
        items.append(.beginMask)
        let unsupported = statistics.unsupported
        visit(mask, parent: node.shown, space: node.space)
        if items.count == mark + 1 {
            items.removeLast()
            if statistics.unsupported > unsupported { grouped(opacity) { paint(node) } }
            return
        }
        let content = items.count
        items.append(.maskContent)
        grouped(opacity) { paint(node) }
        if items.count == content + 1 { items.removeSubrange(mark...) } else { items.append(.endMask) }
    }

    private func plainClip(_ mask: CALayer, of node: GPUIMirrorNode) -> (rect: CGRect, radii: GPUIRadii)? {
        guard kind(of: mask) == .plain else { return nil }
        let shown = displayed(mask)
        guard shown.contents == nil, mask.sublayers?.isEmpty ?? true, shown.opacity == 1, shown.shadowOpacity == 0, mask.mask == nil,
              color(shown.backgroundColor) & 0xFF == 0xFF else { return nil }
        let space = node.space.child(shown, of: node.shown).space
        let clip = GPUIMirrorNode(layer: mask, shown: shown, kind: .plain, space: space, bounds: shown.bounds)
        guard GPUIMirrorSpace.isAligned(space.upright), !needsPush(clip) else { return nil }
        return (clip.rect, clip.radii)
    }

    private static let glassContainer: AnyClass? = NSClassFromString("NSGlassEffectContainerView")

    private static func isGlassContainer(_ layer: CALayer) -> Bool {
        guard let glassContainer, let delegate = layer.delegate else { return false }
        return (delegate as? NSView)?.isKind(of: glassContainer) == true
    }

    private func glass(_ node: GPUIMirrorNode) -> UInt32 {
        guard #available(macOS 26.0, *), let view = node.layer.delegate as? NSView else { return 0 }
        let content: NSView?
        var tint: CGColor?
        if let effect = view as? NSGlassEffectView {
            content = effect.contentView
            tint = effect.tintColor?.cgColor
        } else if let container = view as? NSGlassEffectContainerView {
            content = container.contentView
        } else {
            return 0
        }
        var path: [(CALayer, CALayer)] = []
        var child = content?.layer
        while let current = child, current !== node.layer, let parent = current.superlayer {
            path.append((parent, current))
            child = parent
        }
        if child === node.layer {
            for (parent, only) in path { onlyChild[ObjectIdentifier(parent)] = .some(only) }
        } else {
            onlyChild[ObjectIdentifier(node.layer)] = .some(nil)
        }
        return color(tint)
    }

    private func paint(_ node: GPUIMirrorNode) {
        let layer = node.layer, shown = node.shown
        let glassTint = node.kind == .material || Self.isGlassContainer(layer) ? glass(node) : 0
        let rect = node.rect
        if node.kind == .native {
            let area = rect.intersection(node.space.clip)
            if !area.isNull, !area.isEmpty { natives.append(area.applying(node.space.surface)) }
            return
        }
        let first = items.count
        let radii = node.radii
        let masks = shown.masksToBounds
        let visible = rect.intersects(node.space.clip)
        var quad = GPUIQuad(rect: rect, radii: radii)
        if visible { quad.fill = color(shown.backgroundColor) }
        if !masks, shown.shadowOpacity > 0 { shadow(node, into: &quad) }
        let hasBase = quad.fill != 0 || quad.shadow.color != 0
        if hasBase { items.append(.quad(quad)) }
        let base = items.count
        var walks = true
        let clips = masks && (!radii.isZero || !rect.contains(node.space.clip))
        var inner = node
        if masks { inner.space.clip = node.space.clip.intersection(rect) }
        let contents = visible || (!masks && contentsOverflow(node)) ? contents(of: node) : nil
        if node.kind.isSpecial {
            let draw = {
                switch self.hook?.paint(inner, in: self) ?? .unsupported {
                case .unsupported: self.statistics.unsupported += 1
                case .paint: break
                case .subtree: walks = false
                }
            }
            if clips { scoped(.pushClip(rect, radii), .popClip, draw) } else { draw() }
            if visible, glassTint != 0 { items.append(.quad(GPUIQuad(rect: rect, radii: radii, fill: glassTint))) }
        }
        let hasChildren = walks && layer.sublayers != nil
        let draw = {
            if let contents { self.image(contents, in: inner, rounded: false) }
            if hasChildren { self.children(of: inner) }
        }
        if clips, !inner.space.clip.isEmpty {
            if !hasChildren, let contents, image(contents, in: inner, rounded: true) {} else {
                scoped(.pushClip(rect, radii), .popClip, draw)
            }
        } else if !masks || !inner.space.clip.isEmpty {
            draw()
        }
        let borderWidth = shown.borderWidth
        if visible, borderWidth > 0 {
            let border = color(shown.borderColor)
            if border != 0 {
                let width = Float(borderWidth * node.space.scale)
                if hasBase, items.count == base, quad.rect == rect {
                    quad.borderWidth = width
                    quad.border = border
                    items[base - 1] = .quad(quad)
                } else {
                    items.append(.quad(GPUIQuad(rect: rect, radii: radii, borderWidth: width, border: border)))
                }
            }
        }
        if items.count > first { statistics.drawn += 1 }
    }

    private func shadow(_ node: GPUIMirrorNode, into quad: inout GPUIQuad) {
        let shown = node.shown
        let tint = GPUIColor.faded(color(shown.shadowColor), shown.shadowOpacity)
        guard tint & 0xFF != 0 else { return }
        var box = quad.rect
        if let path = shown.shadowPath {
            guard !path.isEmpty else { return }
            box = node.space.rect(path.boundingBoxOfPath)
        } else if color(shown.backgroundColor) & 0xFF == 0 {
            guard let image = shown.contents.flatMap({ _ in contents(of: node) }), image.opaque else {
                if !silhouette(node, color: tint) { statistics.unsupported += 1 }
                return
            }
        }
        let scale = node.space.scale
        let offset = shown.shadowOffset
        let x = offset.width * scale, y = offset.height * scale * (node.space.flipped ? 1 : -1)
        let blur = shown.shadowRadius * scale
        let reach = box.offsetBy(dx: x, dy: y).insetBy(dx: -3 * blur, dy: -3 * blur)
        guard reach.intersects(node.space.clip) else { return }
        let shadow = GPUIShadow(x: Float(x), y: Float(y), blur: Float(blur), color: tint)
        if box == quad.rect {
            quad.shadow = shadow
        } else {
            items.append(.quad(GPUIQuad(rect: box, radii: quad.radii, shadow: shadow)))
        }
    }

    private func silhouette(_ node: GPUIMirrorNode, color: UInt32) -> Bool {
        let shown = node.shown
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard let contents = node.layer.contents, CFGetTypeID(contents as AnyObject) == CGImage.typeID,
              shown.contentsRect == unit, shown.contentsCenter == unit else { return false }
        let image = contents as! CGImage
        let density = max(0.01, shown.contentsScale)
        let natural = CGSize(width: CGFloat(image.width) / density, height: CGFloat(image.height) / density)
        let gravity = shown.contentsGravity
        let placed = gravity == .resize ? node.bounds : Self.placed(natural, gravity, in: node.bounds)
        guard placed.width > 0, placed.height > 0 else { return true }
        let padding = Int((3 * shown.shadowRadius * density).rounded(.up)) + 1
        guard let shadow = resources.shadow(of: image, width: Int((placed.width * density).rounded(.up)), height: Int((placed.height * density).rounded(.up)),
                                            blur: shown.shadowRadius * density, padding: padding, color: color | 0xFF) else { return false }
        let offset = shown.shadowOffset
        let target = node.space.rect(placed.insetBy(dx: -CGFloat(padding) / density, dy: -CGFloat(padding) / density).offsetBy(dx: offset.width, dy: offset.height))
        guard target.intersects(node.space.clip) else { return true }
        items.append(.image(GPUIImage(resource: shadow.resource, rect: target, opacity: Float(color & 0xFF) / 255)))
        return true
    }

    private func contentsOverflow(_ node: GPUIMirrorNode) -> Bool {
        let shown = node.shown
        guard let contents = node.layer.contents, shown.contentsGravity != .resize, CFGetTypeID(contents as AnyObject) == CGImage.typeID else { return false }
        let image = contents as! CGImage
        let part = shown.contentsRect, density = max(0.01, shown.contentsScale)
        let natural = CGSize(width: CGFloat(image.width) * part.width / density, height: CGFloat(image.height) * part.height / density)
        guard natural.width > 0, natural.height > 0 else { return false }
        return node.space.rect(Self.placed(natural, shown.contentsGravity, in: node.bounds)).intersects(node.space.clip)
    }

    private func contents(of node: GPUIMirrorNode) -> GPUIMirrorResources.Shown? {
        guard var contents = node.shown.contents else { return nil }
        if node.shown !== node.layer, CFGetTypeID(contents as AnyObject) != CGImage.typeID, let model = node.layer.contents { contents = model }
        return resources.contents(contents, of: node.layer)
    }

    @discardableResult
    private func image(_ contents: GPUIMirrorResources.Shown, in node: GPUIMirrorNode, rounded: Bool) -> Bool {
        let shown = node.shown
        let bounds = node.bounds
        guard bounds.size.width > 0, bounds.size.height > 0 else { return true }
        let flipped = node.space.flipped
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        func upright(_ value: CGRect) -> CGRect {
            flipped ? value : CGRect(x: value.origin.x, y: 1 - value.origin.y - value.size.height, width: value.size.width, height: value.size.height)
        }
        let part = shown.contentsRect
        let source = part == unit ? unit : upright(part)
        let density = max(0.01, shown.contentsScale)
        let natural = CGSize(width: contents.size.width * source.width / density, height: contents.size.height * source.height / density)
        guard natural.width > 0, natural.height > 0 else { return true }
        let center = shown.contentsCenter
        let gravity = shown.contentsGravity
        if center != unit, gravity == .resize {
            guard !rounded else { return false }
            slices(contents, source: source, natural: natural, center: upright(center), in: node)
            return true
        }
        let target = node.space.rect(gravity == .resize ? bounds : Self.placed(natural, gravity, in: bounds))
        return emit(contents, source: source, target: target, in: node, rounded: rounded)
    }

    static func placed(_ size: CGSize, _ gravity: CALayerContentsGravity, in bounds: CGRect) -> CGRect {
        var size = size
        if gravity == .resizeAspect || gravity == .resizeAspectFill {
            let x = bounds.width / size.width, y = bounds.height / size.height
            let ratio = gravity == .resizeAspect ? min(x, y) : max(x, y)
            size = CGSize(width: size.width * ratio, height: size.height * ratio)
        }
        var origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        if gravity == .left || gravity == .topLeft || gravity == .bottomLeft { origin.x = bounds.minX }
        if gravity == .right || gravity == .topRight || gravity == .bottomRight { origin.x = bounds.maxX - size.width }
        if gravity == .top || gravity == .topLeft || gravity == .topRight { origin.y = bounds.maxY - size.height }
        if gravity == .bottom || gravity == .bottomLeft || gravity == .bottomRight { origin.y = bounds.minY }
        return CGRect(origin: origin, size: size)
    }

    private func emit(_ contents: GPUIMirrorResources.Shown, source: CGRect, target: CGRect, in node: GPUIMirrorNode, rounded: Bool) -> Bool {
        var limits = CGRect(x: target.minX - source.minX / source.width * target.width, y: target.minY - source.minY / source.height * target.height,
                            width: target.width / source.width, height: target.height / source.height)
        limits = limits.intersection(target)
        let rect = node.rect
        if rounded { limits = limits.intersection(rect) }
        guard !limits.isNull, limits.width > 0, limits.height > 0, limits.intersects(node.space.clip) else { return true }
        let radii = rounded ? node.radii : .zero
        if !radii.isZero, abs(limits.minX - rect.minX) > 0.01 || abs(limits.maxX - rect.maxX) > 0.01
            || abs(limits.minY - rect.minY) > 0.01 || abs(limits.maxY - rect.maxY) > 0.01 { return false }
        var crop = source
        if limits != target {
            let x = source.width / target.width, y = source.height / target.height
            crop = CGRect(x: source.minX + (limits.minX - target.minX) * x, y: source.minY + (limits.minY - target.minY) * y,
                          width: limits.width * x, height: limits.height * y)
        }
        items.append(.image(GPUIImage(resource: contents.resource, rect: limits, radii: radii, source: crop)))
        return true
    }

    private func slices(_ contents: GPUIMirrorResources.Shown, source: CGRect, natural: CGSize, center: CGRect, in node: GPUIMirrorNode) {
        let rect = node.rect
        let device = CGFloat(scale)
        func edges(_ start: CGFloat, _ length: CGFloat, _ size: CGFloat, _ low: CGFloat, _ high: CGFloat) -> [CGFloat] {
            var head = low * size, tail = (1 - high) * size
            if head + tail > length, head + tail > 0 {
                let ratio = length / (head + tail)
                head *= ratio
                tail *= ratio
            }
            let near = ((start + head) * device).rounded() / device, far = ((start + length - tail) * device).rounded() / device
            return [start, near, max(near, far), start + length]
        }
        let ratio = node.space.scale
        let vertical = abs(node.space.local.d)
        let x = edges(rect.minX, rect.width, natural.width * ratio, center.minX, center.maxX)
        let y = edges(rect.minY, rect.height, natural.height * vertical, center.minY, center.maxY)
        let u = [0, center.minX, center.maxX, 1], v = [0, center.minY, center.maxY, 1]
        for row in 0 ..< 3 where y[row + 1] > y[row] && v[row + 1] >= v[row] {
            for column in 0 ..< 3 where x[column + 1] > x[column] && u[column + 1] >= u[column] {
                let target = CGRect(x: x[column], y: y[row], width: x[column + 1] - x[column], height: y[row + 1] - y[row])
                guard target.intersects(node.space.clip) else { continue }
                let texel = CGSize(width: 1 / contents.size.width, height: 1 / contents.size.height)
                let width = max(texel.width, (u[column + 1] - u[column]) * source.width), height = max(texel.height, (v[row + 1] - v[row]) * source.height)
                let part = CGRect(x: min(source.minX + u[column] * source.width, source.maxX - width),
                                  y: min(source.minY + v[row] * source.height, source.maxY - height), width: width, height: height)
                items.append(.image(GPUIImage(resource: contents.resource, rect: target, source: part)))
            }
        }
    }
}
#endif
