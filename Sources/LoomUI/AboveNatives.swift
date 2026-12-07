import LoomPlatform
import LoomCore

enum LoomLiftTracking {
    private static let renderers = NSMapTable<LoomFollowHub, Renderer>.weakToWeakObjects()
    private static var active = false

    static func setTracking(_ on: Bool, renderer: Renderer) {
        if on {
            renderers.setObject(renderer, forKey: renderer.followHub)
        } else {
            renderers.removeObject(forKey: renderer.followHub)
        }
        active = renderers.count > 0
    }

    static func renderer(for hub: LoomFollowHub?) -> Renderer? {
        guard active, let hub else { return nil }
        return renderers.object(forKey: hub)
    }

    static func tracks(_ hub: LoomFollowHub?) -> Bool {
        renderer(for: hub) != nil
    }
}

final class LoomLiftAddAction: NSObject, CAAction {
    let animation: CAAnimation

    init(_ animation: CAAnimation) { self.animation = animation }

    func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {
        (object as? CALayer)?.add(animation, forKey: event)
    }
}

struct LoomLiftStamp {
    let stamp: LoomFollowStamp
    let animation: CAAnimation
    let renderPass: Int
}

final class LoomRaisedAnchor {
    struct MirrorGeometry: Equatable {
        let sx: CGFloat
        let sy: CGFloat
        let pivot: CGPoint

        init(_ geometry: LoomNativeFollow.Geometry) {
            sx = geometry.sx
            sy = geometry.sy
            pivot = geometry.pivot
        }
    }

    weak var element: Element?
    weak var source: CALayer?
    weak var scroll: Element?
    var offset: CGPoint = .zero
    var origin: CGPoint = .zero
    var clip: CGRect = .zero
    var fade: Double = 0
    var inScroll = false
    weak var space: CALayer?
    let followsRow: Bool
    let layer: CALayer
    let content: CALayer?
    var hostLayer: CALayer { content ?? layer }
    var hasClip = false
    var placed = false
    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1
    var mirrorGeometries: [String: MirrorGeometry] = [:]
    weak var attachmentLayer: LoomAttachmentLayer?
    var attachmentProxy: LoomAttachmentRaisedProxy?
    var isAttachment: Bool { attachmentLayer != nil }

    init(_ e: Element, scroll: Element? = nil, followsRow: Bool = false, attachment: LoomAttachmentLayer? = nil) {
        element = e
        self.scroll = scroll
        self.followsRow = scroll != nil && followsRow
        self.attachmentLayer = attachment
        if scroll != nil && followsRow {
            layer = LoomScrollRaisedLayer()
            layer.anchorPoint = .zero
            layer.masksToBounds = false
            layer.allowsGroupOpacity = true
            layer.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull(), "cornerRadius": NSNull(), "opacity": NSNull(), "transform": NSNull(), "masksToBounds": NSNull()]
            let inner = CALayer()
            inner.anchorPoint = .zero
            inner.masksToBounds = false
            inner.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull(), "transform": NSNull()]
            layer.addSublayer(inner)
            content = inner
        } else {
            layer = scroll == nil ? CALayer() : LoomScrollRaisedLayer()
            layer.anchorPoint = .zero
            layer.masksToBounds = true
            layer.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull(), "cornerRadius": NSNull(), "opacity": NSNull()]
            content = nil
        }
    }

    func shiftVertical(by delta: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        origin.y += delta
        if hasClip { clip.origin.y += delta }
        layer.position.y += delta
        CATransaction.commit()
    }
}

final class LoomAttachmentRaisedProxy: LoomHostFramedControl {
    static let keyPrefix = -1
    private static var nextSerial = 0
    let key: [Int]
    let view: LoomPlatformView
    weak var anchor: LoomRaisedAnchor?
    weak var placement: LoomAttachmentLayer?
    var lastY: CGFloat = 0

    init(anchor: LoomRaisedAnchor, placement: LoomAttachmentLayer, bounds: CGRect) {
        Self.nextSerial &+= 1
        key = [Self.keyPrefix, Self.nextSerial]
        let host = LoomPresentationHost(frame: bounds)
        #if os(iOS)
        host.accessibilityElementsHidden = true
        #else
        host.setAccessibilityChildren([])
        #endif
        host.backingLayer?.allowsGroupOpacity = true
        host.foreground.removeFromSuperlayer()
        view = host
        self.anchor = anchor
        self.placement = placement
        lastY = placement.position.y
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func slotChanged(_ frame: CGRect) {
        guard let anchor, anchor.element?.rendered == true else { return }
        let delta = frame.minY - lastY
        guard delta != 0 else { return }
        lastY = frame.minY
        anchor.shiftVertical(by: delta)
    }

    func syncPlacement(_ placement: LoomAttachmentLayer, element: Element, sharesClock: Bool) {
        if let old = self.placement, old !== placement { old.members[key] = nil }
        self.placement = placement
        let existing = placement.members[key]
        let member = existing ?? LoomAttachmentLayer.Native(element, control: self)
        member.element = element
        member.frame = CGRect(x: 0, y: placement.position.y, width: 1, height: 1)
        if existing == nil { placement.members[key] = member }
        lastY = placement.position.y
        guard let backing = view.backingLayer else { return }
        if existing == nil {
            placement.copyPositionTrack(to: backing, sharesClock: sharesClock)
            if placement.animation(forKey: LoomAttachmentLayer.passPositionKey) != nil ||
                placement.animation(forKey: LoomAttachmentLayer.passOpacityKey) != nil {
                placement.copyPassTracks(to: backing)
            }
        }
        if placement.drivesVisibility {
            if view.alphaValue != CGFloat(placement.opacity) {
                view.alphaValue = CGFloat(placement.opacity)
            }
            if backing.opacity != placement.opacity {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                backing.opacity = placement.opacity
                CATransaction.commit()
            }
            if backing.animation(forKey: LoomAttachmentLayer.opacityKey) == nil,
               let fade = placement.animation(forKey: LoomAttachmentLayer.opacityKey)?.copy() as? CAAnimation {
                if fade.beginTime != 0 {
                    fade.beginTime = backing.convertTime(placement.convertTime(fade.beginTime, to: nil), from: nil)
                }
                backing.add(fade, forKey: LoomAttachmentLayer.opacityKey)
            }
        } else {
            if view.alphaValue != 1 {
                view.alphaValue = 1
            }
            if backing.opacity != 1 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                backing.opacity = 1
                CATransaction.commit()
            }
        }
    }

    func detach() {
        placement?.members[key] = nil
        placement = nil
    }
}

enum LoomRaisedFollow {
    static let keyPrefix = "loom.lift."

    static func tag(_ source: CALayer) -> String {
        String(UInt(bitPattern: ObjectIdentifier(source).hashValue), radix: 36)
    }

    static func mirrorPrefix(_ source: CALayer, key: String, serial: UInt64) -> String {
        "\(keyPrefix)\(tag(source)).\(key).\(serial)"
    }

    static func isMirror(_ mirror: String, ofPrefix prefix: String) -> Bool {
        mirror == prefix || (mirror.hasPrefix(prefix) && mirror.dropFirst(prefix.count).first == ".")
    }
    static let liftPaths: Set<String> = [
        "opacity", "transform",
        "transform.scale", "transform.scale.x", "transform.scale.y",
        "transform.translation.x", "transform.translation.y",
        "position", "position.x", "position.y",
    ]

    static func isLiftable(_ animation: CAAnimation, key: String) -> Bool {
        if key == LoomGlassTouch.key || key.hasPrefix("loom.reveal.") { return false }
        if let group = animation as? CAAnimationGroup {
            return group.animations?.contains { isLiftable($0, key: key) } ?? false
        }
        guard let property = animation as? CAPropertyAnimation, let path = property.keyPath, liftPaths.contains(path) else { return false }
        if key == LoomView.pressScaleKey { return true }
        return animation.repeatCount <= 1 && animation.isRemovedOnCompletion
    }

    static func mirrors(of animation: CAAnimation, key: String, from source: CALayer, to target: CALayer,
                        geometry: LoomNativeFollow.Geometry, stamp: LoomFollowStamp,
                        opacityFactor: Float) -> [(suffix: String, animation: CAAnimation, movesPosition: Bool)] {
        if let group = animation as? CAAnimationGroup {
            var result: [(String, CAAnimation, Bool)] = []
            for child in group.animations ?? [] {
                for (suffix, converted, moves) in single(child, key: key, source: source, geometry: geometry, factor: opacityFactor) {
                    guard let wrapper = group.copy() as? CAAnimationGroup else { continue }
                    wrapper.animations = [converted]
                    result.append((suffix, retimed(wrapper, original: group, source: source, target: target, stamp: stamp), moves))
                }
            }
            return result
        }
        return single(animation, key: key, source: source, geometry: geometry, factor: opacityFactor).map { suffix, converted, moves in
            (suffix, retimed(converted, original: animation, source: source, target: target, stamp: stamp), moves)
        }
    }

    private static func retimed(_ converted: CAAnimation, original: CAAnimation, source: CALayer, target: CALayer, stamp: LoomFollowStamp) -> CAAnimation {
        converted.delegate = nil
        if original.beginTime != 0 {
            converted.beginTime = target.convertTime(source.convertTime(original.beginTime, to: nil), from: nil)
        } else if !((converted as? CAPropertyAnimation)?.isAdditive ?? false) || CACurrentMediaTime() - stamp.at > LoomNativeFollow.lateAge {
            converted.beginTime = target.convertTime(stamp.at, from: nil)
            if converted.fillMode == .removed { converted.fillMode = .backwards }
        }
        return converted
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    private static func single(_ animation: CAAnimation, key: String, source: CALayer, geometry g: LoomNativeFollow.Geometry,
                               factor: Float) -> [(String, CAAnimation, Bool)] {
        guard isLiftable(animation, key: key), let property = animation as? CAPropertyAnimation, let path = property.keyPath,
              let copy = property.copy() as? CAPropertyAnimation else { return [] }
        switch path {
        case "opacity":
            return opacity(copy, source: source, factor: factor)
        case "transform":
            return transform(copy, source: source, geometry: g)
        case "transform.translation.x", "position.x":
            return translation(copy, path: path, source: source, scale: g.sx, target: "position.x", suffix: ".x")
        case "transform.translation.y", "position.y":
            return translation(copy, path: path, source: source, scale: g.sy, target: "position.y", suffix: ".y")
        case "position":
            return point(copy, source: source, geometry: g)
        case "transform.scale":
            return scale(copy, path: path, source: source, geometry: g, x: true, y: true)
        case "transform.scale.x":
            return scale(copy, path: path, source: source, geometry: g, x: true, y: false)
        case "transform.scale.y":
            return scale(copy, path: path, source: source, geometry: g, x: false, y: true)
        default:
            return []
        }
    }

    private static func opacity(_ copy: CAPropertyAnimation, source: CALayer, factor: Float) -> [(String, CAAnimation, Bool)] {
        if let basic = copy as? CABasicAnimation {
            guard let from = number(basic.fromValue) else { return [] }
            basic.fromValue = NSNumber(value: Float(from) * factor)
            basic.toValue = NSNumber(value: Float(number(basic.toValue) ?? Double(source.opacity)) * factor)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { NSNumber(value: Float(number($0) ?? 1) * factor) }
        } else {
            return []
        }
        let suffix = factor == 1 ? "" : ".o\(Int((factor * 1000).rounded()))"
        return [(suffix, copy, false)]
    }

    private static func translation(_ copy: CAPropertyAnimation, path: String, source: CALayer, scale: CGFloat,
                                    target: String, suffix: String) -> [(String, CAAnimation, Bool)] {
        let model = copy.isAdditive ? 0 : CGFloat(number(source.value(forKeyPath: path)) ?? 0)
        func delta(_ value: Any?) -> NSNumber? { number(value).map { NSNumber(value: Double((CGFloat($0) - model) * scale)) } }
        if let basic = copy as? CABasicAnimation {
            guard let from = delta(basic.fromValue) else { return [] }
            basic.fromValue = from
            basic.toValue = delta(basic.toValue) ?? NSNumber(value: 0)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { delta($0) ?? NSNumber(value: 0) }
        } else {
            return []
        }
        copy.keyPath = target
        copy.isAdditive = true
        return [(suffix, copy, true)]
    }

    private static func point(_ copy: CAPropertyAnimation, source: CALayer, geometry g: LoomNativeFollow.Geometry) -> [(String, CAAnimation, Bool)] {
        if let basic = copy as? CABasicAnimation, let from = (basic.fromValue as? NSValue)?.pointValue {
            let model = basic.isAdditive ? CGPoint.zero : source.position
            let to = (basic.toValue as? NSValue)?.pointValue ?? model
            var result: [(String, CAAnimation, Bool)] = []
            for (suffix, target, scale, a, b, m) in [(".x", "position.x", g.sx, from.x, to.x, model.x), (".y", "position.y", g.sy, from.y, to.y, model.y)] {
                let da = (a - m) * scale
                let db = (b - m) * scale
                guard da != 0 || db != 0, let axis = basic.copy() as? CABasicAnimation else { continue }
                axis.keyPath = target
                axis.fromValue = NSNumber(value: Double(da))
                axis.toValue = NSNumber(value: Double(db))
                axis.byValue = nil
                axis.isAdditive = true
                result.append((suffix, axis, true))
            }
            return result
        }
        if let keyframes = copy as? CAKeyframeAnimation, let values = keyframes.values {
            let model = keyframes.isAdditive ? CGPoint.zero : source.position
            keyframes.values = values.map { value in
                let p = (value as? NSValue)?.pointValue ?? model
                return NSValue(point: CGPoint(x: (p.x - model.x) * g.sx, y: (p.y - model.y) * g.sy))
            }
            keyframes.keyPath = "position"
            keyframes.isAdditive = true
            return [("", keyframes, true)]
        }
        return []
    }

    private static func transform(_ copy: CAPropertyAnimation, source: CALayer, geometry g: LoomNativeFollow.Geometry) -> [(String, CAAnimation, Bool)] {
        if let keyframes = copy as? CAKeyframeAnimation {
            guard let values = keyframes.values, !values.isEmpty else { return [] }
            let base = keyframes.isAdditive ? CATransform3DIdentity : source.transform
            guard LoomNativeFollow.isPlain(base), abs(base.m11) > 1e-6, abs(base.m22) > 1e-6 else { return [] }
            let inverse = CATransform3DInvert(base)
            var deltas: [Any] = []
            var moves = false
            for value in values {
                guard let t = (value as? NSValue)?.caTransform3DValue, LoomNativeFollow.isPlain(t) else { return [] }
                let delta = g.relative(CATransform3DConcat(inverse, t))
                if !CATransform3DIsIdentity(delta) { moves = true }
                deltas.append(NSValue(caTransform3D: delta))
            }
            guard moves else { return [] }
            keyframes.values = deltas
            keyframes.isAdditive = true
            return [("", keyframes, true)]
        }
        guard let basic = copy as? CABasicAnimation, let from = (basic.fromValue as? NSValue)?.caTransform3DValue else { return [] }
        let to = (basic.toValue as? NSValue)?.caTransform3DValue ?? source.transform
        guard LoomNativeFollow.isPlain(from), LoomNativeFollow.isPlain(to), abs(to.m11) > 1e-6, abs(to.m22) > 1e-6 else { return [] }
        let delta = g.relative(CATransform3DConcat(CATransform3DInvert(to), from))
        guard !CATransform3DIsIdentity(delta) else { return [] }
        basic.fromValue = NSValue(caTransform3D: delta)
        basic.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        basic.byValue = nil
        basic.isAdditive = true
        return [("", basic, true)]
    }

    private static func scale(_ copy: CAPropertyAnimation, path: String, source: CALayer, geometry g: LoomNativeFollow.Geometry, x: Bool, y: Bool) -> [(String, CAAnimation, Bool)] {
        let model = number(source.value(forKeyPath: path)).flatMap { abs($0) > 1e-6 ? CGFloat($0) : nil } ?? 1
        func matrix(_ value: Any?) -> NSValue? {
            guard let v = number(value) else { return nil }
            let relative = CGFloat(v) / model
            let scaled = CATransform3DMakeScale(x ? relative : 1, y ? relative : 1, 1)
            return NSValue(caTransform3D: g.relative(scaled))
        }
        if let basic = copy as? CABasicAnimation {
            guard let from = matrix(basic.fromValue) else { return [] }
            basic.fromValue = from
            basic.toValue = matrix(basic.toValue) ?? NSValue(caTransform3D: CATransform3DIdentity)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { matrix($0) ?? NSValue(caTransform3D: CATransform3DIdentity) }
        } else {
            return []
        }
        copy.keyPath = "transform"
        copy.isAdditive = true
        return [("", copy, true)]
    }
}

extension LoomLayer {
    func noteLiftAnimation(_ animation: CAAnimation, forKey key: String) {
        guard LoomRaisedFollow.isLiftable(animation, key: key),
              let renderer = LoomLiftTracking.renderer(for: followHub) else { return }
        let copied = (animation.copy() as? CAAnimation) ?? animation
        copied.delegate = nil
        if let basic = copied as? CABasicAnimation, basic.keyPath == "opacity", basic.toValue == nil {
            let from = (basic.fromValue as? NSNumber)?.floatValue
            if from != opacity { basic.toValue = NSNumber(value: opacity) }
        }
        let entry = LoomLiftStamp(stamp: LoomNativeFollow.stamp(), animation: copied, renderPass: renderer.renders)
        let previous: LoomLiftStamp?
        if var stamps = liftStamps {
            if stamps.count > 8 {
                stamps = stamps.filter { $0.value.renderPass == renderer.renders || self.animation(forKey: $0.key) != nil }
            }
            previous = stamps.updateValue(entry, forKey: key)
            liftStamps = stamps
        } else {
            previous = nil
            liftStamps = [key: entry]
        }
        renderer.mirrorLiftAnimation(copied, key: key, entry: entry, from: self, replacing: previous?.stamp.serial)
    }
}

final class LoomScrollRaisedLayer: CALayer {}

final class LoomOverMediaMark {
    static let enabled = ProcessInfo.processInfo.environment["TG_LOOM_SCROLL_MEDIA_ORDER"] != "0"
    weak var element: Element?
    var suspended = false

    init(_ e: Element) {
        element = e
    }
}

final class LoomScrollRaisedView: LoomPlatformView {
    weak var owner: LoomView?
    weak var scroll: Element?
    var isAttachment = false
    let content = CALayer()

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        #if os(macOS)
        layerContentsRedrawPolicy = .never
        #endif
        content.anchorPoint = .zero
        content.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        backingLayer?.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    func ownerHit(at p: CGPoint) -> LoomView? {
        guard let owner, let scroll, !isHidden else { return nil }
        return owner.renderer.scrollRaisedHit(p, scroll: scroll, attachment: isAttachment) ? owner : nil
    }

    func addAttachmentProxy(_ proxy: LoomAttachmentRaisedProxy) {
        let inner = CGRect(origin: .zero, size: bounds.size)
        if proxy.view.frame != inner { proxy.view.frame = inner }
        addSubview(proxy.view)
    }

    func fit(_ bounds: CGRect) {
        if frame != bounds { frame = bounds }
        let inner = CGRect(origin: .zero, size: bounds.size)
        if content.frame != inner {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.frame = inner
            CATransaction.commit()
        }
        for subview in subviews where subview is LoomPresentationHost {
            if subview.frame != inner { subview.frame = inner }
        }
    }
}

final class LoomRaisedView: LoomPlatformView {
    weak var owner: LoomView?
    weak var scroll: Element?
    weak var space: CALayer?
    let content = CALayer()

    override init(frame frameRect: CGRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        #if os(macOS)
        layerContentsRedrawPolicy = .never
        #endif
        backingLayer?.masksToBounds = true
        content.anchorPoint = .zero
        content.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        backingLayer?.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    func ownerHit(at p: CGPoint, subview: () -> LoomPlatformView?) -> LoomPlatformView? {
        guard let owner = owner, !isHidden else { return nil }
        if let v = subview(), v !== self { return v }
        return owner.renderer.raisedHit(p, in: content) ? owner : nil
    }

    func fit(_ bounds: CGRect) {
        if frame != bounds { frame = bounds }
        let inner = CGRect(origin: .zero, size: bounds.size)
        if content.frame != inner {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.frame = inner
            CATransaction.commit()
        }
    }
}

extension Renderer {
    static func reaches(_ l: CALayer, _ top: CALayer) -> Bool {
        var x: CALayer? = l
        while let y = x {
            if y === top { return true }
            x = y.superlayer
        }
        return false
    }

    func routeRaised(_ e: Element, host: CALayer, offset: CGPoint, forced: Bool, visible: CGRect?, revisit: Bool) -> Bool {
        let id = ObjectIdentifier(e)
        if !e.style.aboveNatives, (!overMedia.isEmpty && overMedia[id]?.element === e) || (!scrollRaised.isEmpty && scrollRaised[id] != nil) {
            return routeOverMedia(e, host: host, offset: offset, forced: forced, visible: visible, revisit: revisit)
        }
        var rerouted = false
        if !scrollRaised.isEmpty, let a = scrollRaised[id] {
            unroute(e, a)
            rerouted = true
        }
        let existing = raised[id]
        if let a = existing, host === a.layer { return false }
        guard e.style.aboveNatives, !walkingLifted, let (top, space) = raisedTarget(e, existing) else {
            if let a = existing {
                unroute(e, a)
            } else if !rerouted {
                return false
            }
            walk(e, host: host, offset: offset, forced: true, visible: visible, revisit: revisit)
            return true
        }
        let anchor: LoomRaisedAnchor
        if let a = existing {
            anchor = a
        } else {
            if e.rendered || e.renderObject != nil { detach(e) }
            anchor = LoomRaisedAnchor(e)
            top.addSublayer(anchor.layer)
            raised[id] = anchor
        }
        if anchor.layer.superlayer !== top { top.addSublayer(anchor.layer) }
        anchor.inScroll = space != nil
        anchor.space = space
        anchor.source = host
        anchor.offset = offset
        anchor.fade = Renderer.ownFade(e)?.duration ?? 0
        placeRaised(anchor)
        walk(e, host: anchor.layer, offset: .zero, forced: forced || existing == nil, visible: nil, revisit: revisit)
        return true
    }

    private func routeOverMedia(_ e: Element, host: CALayer, offset: CGPoint, forced: Bool, visible: CGRect?, revisit: Bool) -> Bool {
        let id = ObjectIdentifier(e)
        var rerouted = false
        if !raised.isEmpty, let a = raised[id] {
            unroute(e, a)
            rerouted = true
        }
        var existing = scrollRaised[id]
        if let a = existing, host === a.hostLayer { return false }
        let follows = liftedContentFollowsRow
        var overMediaLift = false
        if !overMedia.isEmpty, let mark = overMedia[id], mark.element === e {
            mark.suspended = !Renderer.staysOverMedia(e, followsRow: follows)
            overMediaLift = !mark.suspended
        }
        let lifted = !walkingLifted && overMediaLift
        let scroll = lifted ? Renderer.raisingScroll(e) : nil
        let attachment = follows && scroll != nil ? Renderer.attachmentLayer(for: e, in: scroll!) : nil
        if let a = existing, a.scroll !== scroll || a.followsRow != follows || a.attachmentLayer !== attachment {
            unroute(e, a)
            existing = nil
            rerouted = true
        }
        let hostView: LoomScrollRaisedView?
        if let scroll, existing?.layer.superlayer == nil {
            hostView = scrollRaisedHost?(scroll, attachment != nil)
        } else {
            hostView = nil
        }
        guard let scroll, existing?.layer.superlayer != nil || hostView != nil else {
            if let a = existing { unroute(e, a) } else if !rerouted { return false }
            walk(e, host: host, offset: offset, forced: true, visible: visible, revisit: revisit)
            return true
        }
        let anchor: LoomRaisedAnchor
        if let a = existing {
            anchor = a
        } else {
            if e.rendered || e.renderObject != nil { detach(e) }
            anchor = LoomRaisedAnchor(e, scroll: scroll, followsRow: follows, attachment: attachment)
            if let attachment, let hostView {
                let proxy = LoomAttachmentRaisedProxy(anchor: anchor, placement: attachment, bounds: CGRect(origin: .zero, size: hostView.bounds.size))
                anchor.attachmentProxy = proxy
                hostView.addAttachmentProxy(proxy)
                proxy.view.backingLayer?.addSublayer(anchor.layer)
                let sharesClock = (scroll.renderObject as? ScrollLayer)?.programmaticScroll?.viewport != nil
                proxy.syncPlacement(attachment, element: e, sharesClock: sharesClock)
            } else if let hostView {
                hostView.content.addSublayer(anchor.layer)
            }
            scrollRaised[id] = anchor
        }
        anchor.source = host
        anchor.offset = offset
        anchor.fade = Renderer.ownFade(e)?.duration ?? 0
        if existing == nil { placeScrollRaised(anchor, animation: 0) }
        walk(e, host: anchor.hostLayer, offset: .zero, forced: forced || existing == nil, visible: nil, revisit: revisit)
        return true
    }

    private func raisedTarget(_ e: Element, _ existing: LoomRaisedAnchor?) -> (CALayer, CALayer?)? {
        var scroll: Element?
        var inList = false
        var p = e.parent
        while let x = p {
            if x.kind == .list {
                guard !inList, scroll == nil, raisedScrollHost != nil, liftsOverMedia, followsMedia else { return nil }
                inList = true
            } else if x.kind.isScroll || x.kind == .hlist {
                guard scroll == nil, x.kind == .scroll else { return nil }
                scroll = x
            }
            p = x.parent
        }
        guard let x = scroll else {
            guard !inList, existing?.inScroll != true, let top = existing?.layer.superlayer ?? raisedHost?() else { return nil }
            return (top, nil)
        }
        guard let host = raisedScrollHost, let s = x.renderObject as? ScrollLayer, !s.horizontal else { return nil }
        if let a = existing, a.inScroll, a.space === s.content, let top = a.layer.superlayer { return (top, s.content) }
        guard let top = host(x) else { return nil }
        return (top, s.content)
    }

    private func unroute(_ e: Element, _ a: LoomRaisedAnchor) {
        let id = ObjectIdentifier(e)
        detach(e)
        a.attachmentProxy?.detach()
        a.attachmentProxy?.view.removeFromSuperview()
        a.attachmentProxy = nil
        a.layer.removeFromSuperlayer()
        raised[id] = nil
        scrollRaised[id] = nil
    }

    static func raisingScroll(_ e: Element) -> Element? {
        var p = e.parent
        var found: Element?
        while let x = p {
            if found == nil {
                if x.kind == .hscroll || x.kind == .hlist { return nil }
                if x.kind == .scroll {
                    guard let s = x.renderObject as? ScrollLayer, !s.horizontal, !x.style.aboveNatives else { return nil }
                    found = x
                }
            } else if x.style.aboveNatives {
                return nil
            }
            p = x.parent
        }
        return found
    }

    static func liftStops(_ parent: Element) -> Bool {
        parent.isLazy || parent.kind.isScroll || parent.kind == .list || parent.kind == .hlist
    }

    static func keepsLiftedContent(_ s: ElementStyle, followsRow: Bool = false) -> Bool {
        if followsRow {
            return s.rotation == 0 && s.transform == .null && s.rotation3D == .null && s.cube == .null
        }
        return s.pressScale == 1 && s.opacity >= 1 && s.scale == 1 && s.scaleX == 1 && s.scaleY == 1 && s.rotation == 0
            && s.transform == .null && s.rotation3D == .null && s.cube == .null
    }

    static func attachmentRoot(of e: Element) -> Element? {
        var current: Element? = e
        while let element = current {
            if element.attachmentSpec != nil { return element }
            if liftStops(element) { return nil }
            current = element.parent
        }
        return nil
    }

    static func attachmentLayer(for e: Element, in scroll: Element) -> LoomAttachmentLayer? {
        guard let root = attachmentRoot(of: e), let spec = root.attachmentSpec,
              let layer = (scroll.renderObject as? ScrollLayer)?.attachments[spec.id],
              layer.element === root else { return nil }
        return layer
    }

    static func outermostLiftBlocker(_ media: Element, followsRow: Bool = false) -> Element? {
        var found: Element?
        var current = media
        while let parent = current.parent, !liftStops(parent) {
            if followsRow, current.attachmentSpec != nil { break }
            if !keepsLiftedContent(parent.style, followsRow: followsRow) { found = parent }
            current = parent
        }
        return found
    }

    static func staysOverMedia(_ e: Element, followsRow: Bool = false) -> Bool {
        var current = e
        while let parent = current.parent, !liftStops(parent) {
            if followsRow, current.attachmentSpec != nil { break }
            if !keepsLiftedContent(parent.style, followsRow: followsRow) { return false }
            var after = false
            for s in parent.children {
                if after, !s.style.hidden, !(followsRow && s.attachmentSpec != nil),
                   containsMedia(s, skipsAttachments: followsRow) { return false }
                if s === current { after = true }
            }
            current = parent
        }
        return true
    }

    static func containsMedia(_ e: Element, skipsAttachments: Bool = false) -> Bool {
        if skipsAttachments, e.attachmentSpec != nil { return false }
        if e.kind == .media { return true }
        for c in e.children where containsMedia(c, skipsAttachments: skipsAttachments) { return true }
        return false
    }

    private func unmarkOverMedia(_ s: Element) {
        let id = ObjectIdentifier(s)
        guard overMedia[id]?.element === s else { return }
        overMedia[id] = nil
        s.touched = true
    }

    func markOverMedia(_ media: Element) {
        let follows = liftedContentFollowsRow
        var rect = media.frame.offsetBy(dx: media.style.offsetX, dy: media.style.offsetY)
        var current = media
        var inScroll: Bool?
        var blocker = Renderer.outermostLiftBlocker(media, followsRow: follows)
        while let parent = current.parent, !Renderer.liftStops(parent) {
            if follows, current.attachmentSpec != nil { break }
            let siblings = parent.children
            if siblings.count > 1, parent.kind != .fits, siblings.last !== current, let index = siblings.firstIndex(where: { $0 === current }) {
                var start = index + 1
                if blocker == nil {
                    for i in stride(from: siblings.count - 1, to: index, by: -1)
                        where !siblings[i].style.hidden && !(follows && siblings[i].attachmentSpec != nil) && Renderer.containsMedia(siblings[i], skipsAttachments: follows) {
                        start = i + 1
                        break
                    }
                }
                let kept = blocker == nil ? start : siblings.count
                if !overMedia.isEmpty, kept > index + 1 {
                    for s in siblings[(index + 1)..<kept] { unmarkOverMedia(s) }
                }
                if blocker == nil {
                    for s in siblings[start...] {
                        let style = s.style
                        guard !style.hidden, s.kind != .spacer, !(follows && s.attachmentSpec != nil) else { continue }
                        let frame = s.frame.offsetBy(dx: style.offsetX, dy: style.offsetY)
                        guard frame.width > 0, frame.height > 0, frame.intersects(rect) else { continue }
                        let id = ObjectIdentifier(s)
                        if overMedia[id]?.element === s { continue }
                        if inScroll == nil { inScroll = Renderer.raisingScroll(media) != nil }
                        guard inScroll == true else { return }
                        overMedia[id] = LoomOverMediaMark(s)
                        s.touched = true
                    }
                }
            }
            if !parent.kind.isTransparent {
                rect = rect.offsetBy(dx: parent.frame.minX + parent.style.offsetX, dy: parent.frame.minY + parent.style.offsetY)
            }
            if parent === blocker { blocker = nil }
            current = parent
        }
        if overMedia.count >= overMediaPrune {
            overMedia = overMedia.filter { $0.value.element != nil }
            overMediaPrune = max(256, overMedia.count * 2)
        }
    }

    func scrollHasHostedMedia(_ scroll: Element) -> Bool {
        if (scroll.renderObject as? ScrollLayer)?.mirrorDocument != nil { return true }
        for control in controls.values where control.kind == .media {
            if Renderer.raisingScroll(control) === scroll { return true }
        }
        return false
    }

    func markAttachmentOverMedia(_ element: Element) {
        guard liftedContentFollowsRow, liftsOverMedia, followsMedia, scrollRaisedHost != nil, !walkingLifted, !element.style.aboveNatives else { return }
        let id = ObjectIdentifier(element)
        if !Renderer.containsMedia(element), let scroll = Renderer.raisingScroll(element), scrollHasHostedMedia(scroll) {
            if overMedia[id]?.element !== element {
                overMedia[id] = LoomOverMediaMark(element)
                element.touched = true
            }
        } else if overMedia[id]?.element === element {
            overMedia[id] = nil
            element.touched = true
        }
    }

    @discardableResult
    func placeScrollRaised(_ a: LoomRaisedAnchor, animation: Double) -> Bool {
        guard let e = a.element, let scroll = a.scroll, let scrollLayer = scroll.renderObject as? ScrollLayer,
              let source = a.source, Renderer.reaches(source, scrollLayer.content), a.layer.superlayer != nil else { return false }
        let space = scrollLayer.content
        if let attachment = a.attachmentLayer {
            guard attachment.element != nil, attachment.superlayer != nil,
                  let spec = attachment.spec, scrollLayer.attachments[spec.id] === attachment else { return false }
        }
        let origin = space.convert(a.offset, from: source)
        if !a.followsRow {
            var clip = space.bounds
            var radius: CGFloat = 0
            var p = e.parent
            while let x = p, x !== scroll {
                if x.style.clip, let l = x.renderObject as? CALayer, Renderer.reaches(l, space) {
                    clip = l.convert(l.bounds, to: space)
                    radius = min(x.style.cornerRadius, min(clip.width, clip.height) / 2)
                    break
                }
                p = x.parent
            }
            if clip.isNull { clip = .zero }
            a.origin = origin
            a.clip = clip
            let bounds = CGRect(x: clip.minX - origin.x, y: clip.minY - origin.y, width: clip.width, height: clip.height)
            let l = a.layer
            if l.bounds != bounds { l.bounds = bounds }
            if l.cornerRadius != radius { l.cornerRadius = radius }
            if l.position != clip.origin {
                let from = l.presentation()?.position ?? l.position
                l.position = clip.origin
                if animation > 0 {
                    let move = CABasicAnimation(keyPath: "position")
                    move.fromValue = NSValue(point: from)
                    move.toValue = NSValue(point: clip.origin)
                    move.duration = animation
                    move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    l.add(move, forKey: "position")
                }
            }
            return true
        }
        let px = space.convert(CGPoint(x: a.offset.x + 1, y: a.offset.y), from: source)
        let py = space.convert(CGPoint(x: a.offset.x, y: a.offset.y + 1), from: source)
        let sx = px.x - origin.x
        let sy = py.y - origin.y
        var clip = space.bounds
        var hasClip = false
        var radius: CGFloat = 0
        if !(a.isAttachment && e.attachmentSpec != nil) {
            var p = e.parent
            while let x = p {
                if !a.isAttachment, x === scroll { break }
                if x.style.clip, let l = x.renderObject as? CALayer, Renderer.reaches(l, space) {
                    clip = l.convert(l.bounds, to: space)
                    let scale = min(abs(sx), abs(sy))
                    radius = min(x.style.cornerRadius * scale, min(clip.width, clip.height) / 2)
                    hasClip = true
                    break
                }
                if a.isAttachment, x.attachmentSpec != nil { break }
                p = x.parent
            }
        }
        if clip.isNull { clip = .zero }
        a.origin = origin
        a.clip = clip
        a.hasClip = hasClip
        a.scaleX = sx
        a.scaleY = sy
        let l = a.layer
        let previousPosition = l.position
        let hadPosition = a.placed
        let targetBounds = hasClip ? CGRect(origin: .zero, size: clip.size) : .zero
        let targetPosition = hasClip ? clip.origin : origin
        if l.masksToBounds != hasClip { l.masksToBounds = hasClip }
        if l.cornerRadius != radius { l.cornerRadius = radius }
        if l.bounds != targetBounds { l.bounds = targetBounds }
        if l.position != targetPosition { l.position = targetPosition }
        if let content = a.content {
            let contentPosition = hasClip ? CGPoint(x: origin.x - clip.minX, y: origin.y - clip.minY) : .zero
            if content.position != contentPosition { content.position = contentPosition }
            let transform = (sx == 1 && sy == 1) ? CATransform3DIdentity : CATransform3DMakeScale(sx, sy, 1)
            if !CATransform3DEqualToTransform(content.transform, transform) { content.transform = transform }
        }
        a.placed = true
        if let attachment = a.attachmentLayer, let proxy = a.attachmentProxy {
            let sharesClock = scrollLayer.programmaticScroll?.viewport != nil
            proxy.syncPlacement(attachment, element: e, sharesClock: sharesClock)
        }
        let movedByAncestor = syncScrollRaisedAnchorMotion(a, space: space)
        if !movedByAncestor, !a.isAttachment, hadPosition, animation > 0, previousPosition != targetPosition {
            let from = l.presentation()?.position ?? previousPosition
            let curve = slideCurve ?? flushCurve ?? LoomCurve(kind: .timing("easeOut"), duration: animation, delay: 0)
            l.add(curve.animation(keyPath: "position", from: NSValue(point: from), to: NSValue(point: targetPosition)), forKey: "position")
        }
        return true
    }

    func mirrorLiftAnimation(_ animation: CAAnimation, key: String, entry: LoomLiftStamp, from source: LoomLayer, replacing previousSerial: UInt64?) {
        guard liftedContentFollowsRow, !scrollRaised.isEmpty else { return }
        if let previousSerial { dropLiftMirrors(of: source, key: key, serial: previousSerial) }
        let animatesOpacity = LoomNativeFollow.animatesOpacity(animation)
        let sourceTag = LoomRaisedFollow.tag(source)
        let prefix = "\(LoomRaisedFollow.keyPrefix)\(sourceTag).\(key).\(entry.stamp.serial)"
        var beganTransaction = false
        defer { if beganTransaction { CATransaction.commit() } }
        for a in scrollRaised.values where a.followsRow {
            guard let e = a.element, let scroll = a.scroll,
                  !(a.isAttachment && e.attachmentSpec != nil),
                  let space = (scroll.renderObject as? ScrollLayer)?.content,
                  a.layer.superlayer != nil,
                  Renderer.reaches(source, space) else { continue }
            let target = a.layer
            let skipEntrance = target.animation(forKey: LoomKeyedRowGhost.entranceKey) != nil
            if skipEntrance, key == LoomKeyedRowGhost.entranceKey { continue }
            var foundSource = false
            var staticOpacity: Float = 1
            var animatedOpacity: Float = 1
            var animatedLayer: ObjectIdentifier?
            var x = e.parent
            while let element = x {
                if !a.isAttachment, element === scroll { break }
                let layer = element.renderObject as? LoomLayer
                let level = layer?.opacity ?? Float(element.style.opacity)
                if layer === source {
                    foundSource = true
                    if animatesOpacity, animatedLayer == nil {
                        animatedLayer = ObjectIdentifier(source)
                        animatedOpacity = level
                    } else if let stamps = source.liftStamps, !stamps.isEmpty,
                              animatedLayer == nil, winningLiftOpacityKey(source, stamps: stamps, target: target, skipEntrance: skipEntrance) != nil {
                        animatedLayer = ObjectIdentifier(source)
                        animatedOpacity = level
                    } else {
                        staticOpacity *= level
                    }
                } else if let layer, let stamps = layer.liftStamps, !stamps.isEmpty,
                          animatedLayer == nil, winningLiftOpacityKey(layer, stamps: stamps, target: target, skipEntrance: skipEntrance) != nil {
                    animatedLayer = ObjectIdentifier(layer)
                    animatedOpacity = level
                } else {
                    staticOpacity *= level
                }
                if a.isAttachment, element.attachmentSpec != nil { break }
                x = element.parent
            }
            guard foundSource else { continue }
            if animatesOpacity, animatedLayer != ObjectIdentifier(source) { continue }
            guard let geometry = LoomNativeFollow.Geometry(source: source, target: target, space: space) else { continue }
            let mirrors = LoomRaisedFollow.mirrors(of: animation, key: key, from: source, to: target,
                                                   geometry: geometry, stamp: entry.stamp, opacityFactor: staticOpacity)
            guard !mirrors.isEmpty else { continue }
            if !beganTransaction {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                beganTransaction = true
            }
            let modelOpacity = staticOpacity * animatedOpacity
            if target.opacity != modelOpacity { target.opacity = modelOpacity }
            if animatesOpacity {
                for existingKey in target.animationKeys() ?? []
                    where existingKey.hasPrefix(LoomRaisedFollow.keyPrefix) && !LoomRaisedFollow.isMirror(existingKey, ofPrefix: prefix) {
                    if let existingAnim = target.animation(forKey: existingKey), LoomNativeFollow.animatesOpacity(existingAnim) {
                        target.removeAnimation(forKey: existingKey)
                        a.mirrorGeometries[existingKey] = nil
                    }
                }
                stripDefaultAppearOpacity(e)
            }
            let snapshot = LoomRaisedAnchor.MirrorGeometry(geometry)
            for (suffix, mirror, moves) in mirrors {
                let mirrorKey = prefix + suffix
                target.add(mirror, forKey: mirrorKey)
                if moves { a.mirrorGeometries[mirrorKey] = snapshot }
            }
        }
    }

    private func liveLiftAnimation(for key: String, entry: LoomLiftStamp, on source: LoomLayer, target: CALayer) -> CAAnimation? {
        if let live = source.animation(forKey: key) { return live }
        let prefix = LoomRaisedFollow.mirrorPrefix(source, key: key, serial: entry.stamp.serial)
        if (target.animationKeys() ?? []).contains(where: { LoomRaisedFollow.isMirror($0, ofPrefix: prefix) }) {
            return entry.animation
        }
        if entry.renderPass == renders { return entry.animation }
        return nil
    }

    @discardableResult
    func syncScrollRaisedAnchorMotion(_ a: LoomRaisedAnchor, space: CALayer) -> Bool {
        guard a.followsRow, let e = a.element, let scroll = a.scroll else { return false }
        let target = a.layer
        if a.isAttachment, e.attachmentSpec != nil {
            if target.opacity != 1 { target.opacity = 1 }
            for key in target.animationKeys() ?? [] where key.hasPrefix(LoomRaisedFollow.keyPrefix) {
                target.removeAnimation(forKey: key)
                a.mirrorGeometries[key] = nil
            }
            return false
        }
        let skipEntrance = target.animation(forKey: LoomKeyedRowGhost.entranceKey) != nil
        var staticOpacity: Float = 1
        var animatedOpacity: Float = 1
        var animatedLayer: ObjectIdentifier?
        var animatedOpacityKey: String?
        var hasStamps = false
        var x = e.parent
        while let element = x {
            if !a.isAttachment, element === scroll { break }
            let layer = element.renderObject as? LoomLayer
            let level = layer?.opacity ?? Float(element.style.opacity)
            if let layer, let stamps = layer.liftStamps, !stamps.isEmpty {
                hasStamps = true
                if animatedLayer == nil, let key = winningLiftOpacityKey(layer, stamps: stamps, target: target, skipEntrance: skipEntrance) {
                    animatedLayer = ObjectIdentifier(layer)
                    animatedOpacityKey = key
                    animatedOpacity = level
                } else {
                    staticOpacity *= level
                }
            } else {
                staticOpacity *= level
            }
            if a.isAttachment, element.attachmentSpec != nil { break }
            x = element.parent
        }
        let modelOpacity = staticOpacity * animatedOpacity
        if target.opacity != modelOpacity { target.opacity = modelOpacity }
        if animatedLayer != nil { stripDefaultAppearOpacity(e) }
        var desired: [String: (animation: CAAnimation, geometry: LoomRaisedAnchor.MirrorGeometry?)] = [:]
        var movedByAncestor = false
        if hasStamps {
            x = e.parent
            while let element = x {
                if !a.isAttachment, element === scroll { break }
                if let source = element.renderObject as? LoomLayer, let stamps = source.liftStamps, !stamps.isEmpty,
                   Renderer.reaches(source, space),
                   let geometry = LoomNativeFollow.Geometry(source: source, target: target, space: space) {
                    var tag: String?
                    let snapshot = LoomRaisedAnchor.MirrorGeometry(geometry)
                    for (key, entry) in stamps {
                        if skipEntrance, key == LoomKeyedRowGhost.entranceKey { continue }
                        guard let animation = liveLiftAnimation(for: key, entry: entry, on: source, target: target) else { continue }
                        if LoomNativeFollow.animatesOpacity(animation),
                           animatedLayer != ObjectIdentifier(source) || animatedOpacityKey != key { continue }
                        let mirrors = LoomRaisedFollow.mirrors(of: animation, key: key, from: source, to: target,
                                                               geometry: geometry, stamp: entry.stamp, opacityFactor: staticOpacity)
                        guard !mirrors.isEmpty else { continue }
                        let name = tag ?? LoomRaisedFollow.tag(source)
                        tag = name
                        let prefix = "\(LoomRaisedFollow.keyPrefix)\(name).\(key).\(entry.stamp.serial)"
                        for (suffix, mirror, moves) in mirrors {
                            desired[prefix + suffix] = (mirror, moves ? snapshot : nil)
                            if moves { movedByAncestor = true }
                        }
                    }
                }
                if a.isAttachment, element.attachmentSpec != nil { break }
                x = element.parent
            }
        }
        for key in target.animationKeys() ?? [] where key.hasPrefix(LoomRaisedFollow.keyPrefix) && desired[key] == nil {
            target.removeAnimation(forKey: key)
            a.mirrorGeometries[key] = nil
        }
        if !a.mirrorGeometries.isEmpty {
            a.mirrorGeometries = a.mirrorGeometries.filter { desired[$0.key] != nil }
        }
        for (key, spec) in desired {
            let needsReanchor = spec.geometry != nil && a.mirrorGeometries[key] != spec.geometry
            if target.animation(forKey: key) == nil || needsReanchor {
                target.add(spec.animation, forKey: key)
                if let geometry = spec.geometry { a.mirrorGeometries[key] = geometry }
            }
        }
        return movedByAncestor
    }

    private func winningLiftOpacityKey(_ source: LoomLayer, stamps: [String: LoomLiftStamp], target: CALayer, skipEntrance: Bool) -> String? {
        var bestKey: String?
        var bestSerial: UInt64 = 0
        for (key, entry) in stamps {
            if skipEntrance, key == LoomKeyedRowGhost.entranceKey { continue }
            guard let animation = liveLiftAnimation(for: key, entry: entry, on: source, target: target),
                  LoomNativeFollow.animatesOpacity(animation) else { continue }
            if bestKey == nil || entry.stamp.serial >= bestSerial {
                bestKey = key
                bestSerial = entry.stamp.serial
            }
        }
        return bestKey
    }

    private func stripDefaultAppearOpacity(_ element: Element) {
        if element.style.transition.isEmpty,
           let layer = element.renderObject as? CALayer,
           (layer.animation(forKey: "appear") as? CABasicAnimation)?.keyPath == "opacity" {
            layer.removeAnimation(forKey: "appear")
        }
        for child in element.children where child.attachmentSpec == nil {
            stripDefaultAppearOpacity(child)
        }
    }

    func dropLiftMirrors(of source: CALayer, key: String?, serial: UInt64?) {
        guard liftedContentFollowsRow, !scrollRaised.isEmpty else { return }
        let prefix: String
        if let key, let serial {
            prefix = LoomRaisedFollow.mirrorPrefix(source, key: key, serial: serial)
        } else {
            prefix = "\(LoomRaisedFollow.keyPrefix)\(LoomRaisedFollow.tag(source))"
        }
        for a in scrollRaised.values where a.followsRow {
            for mirror in a.layer.animationKeys() ?? [] where LoomRaisedFollow.isMirror(mirror, ofPrefix: prefix) {
                a.layer.removeAnimation(forKey: mirror)
                a.mirrorGeometries[mirror] = nil
            }
            if !a.mirrorGeometries.isEmpty {
                a.mirrorGeometries = a.mirrorGeometries.filter { !LoomRaisedFollow.isMirror($0.key, ofPrefix: prefix) }
            }
        }
    }

    func syncScrollRaisedMotion() {
        guard liftedContentFollowsRow, !scrollRaised.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for a in scrollRaised.values where a.followsRow {
            guard let e = a.element, e.rendered, let space = (a.scroll?.renderObject as? ScrollLayer)?.content,
                  a.layer.superlayer != nil else { continue }
            syncScrollRaisedAnchorMotion(a, space: space)
        }
        CATransaction.commit()
    }

    func syncScrollRaised(animation: Double) {
        guard !scrollRaised.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, a) in scrollRaised {
            if let e = a.element, e.rendered, placeScrollRaised(a, animation: animation) { continue }
            scrollRaised[id] = nil
            let host = a.attachmentProxy?.view
            a.attachmentProxy?.detach()
            a.attachmentProxy = nil
            Renderer.dropRaised(a.layer, animation: animation, fade: a.fade, content: a.hostLayer, host: host)
        }
        CATransaction.commit()
    }

    func scrollRaisedHit(_ p: CGPoint, scroll: Element, attachment: Bool = false) -> Bool {
        for a in scrollRaised.values where a.scroll === scroll && a.isAttachment == attachment {
            guard let e = a.element, e.rendered, a.clip.contains(p) else { continue }
            if a.followsRow {
                guard a.layer.opacity > 0 else { continue }
                if let placement = a.attachmentLayer, placement.opacity <= 0 { continue }
                guard a.scaleX != 0, a.scaleY != 0 else { continue }
                if Renderer.paintedHit(e, CGPoint(x: (p.x - a.origin.x) / a.scaleX, y: (p.y - a.origin.y) / a.scaleY)) { return true }
            } else {
                if Renderer.paintedHit(e, CGPoint(x: p.x - a.origin.x, y: p.y - a.origin.y)) { return true }
            }
        }
        return false
    }

    func scrollRaisedFrame(_ l: CALayer, frame: CGRect) -> CGRect? {
        var x: CALayer? = l
        while let y = x {
            if y === root { return nil }
            if y is LoomScrollRaisedLayer, let a = scrollRaised.values.first(where: { $0.layer === y }) {
                guard let space = (a.scroll?.renderObject as? ScrollLayer)?.content else { return nil }
                let offset = a.followsRow ? a.layer.position : a.origin
                let r = l.convert(frame, to: a.layer).offsetBy(dx: offset.x, dy: offset.y)
                return space.convert(r, to: root)
            }
            x = y.superlayer
        }
        return nil
    }

    @discardableResult
    func placeRaised(_ a: LoomRaisedAnchor) -> Bool {
        guard let e = a.element, let source = a.source else { return false }
        let space: CALayer
        if a.inScroll {
            guard let s = a.space else { return false }
            space = s
        } else {
            space = root
        }
        guard Renderer.reaches(source, space) else { return false }
        let origin = space.convert(a.offset, from: source)
        var clip = space.bounds
        var radius: CGFloat = 0
        var p = e.parent
        while let x = p {
            if x.style.clip, let l = x.renderObject as? CALayer, Renderer.reaches(l, space) {
                clip = l.convert(l.bounds, to: space).intersection(space.bounds)
                radius = min(x.style.cornerRadius, min(clip.width, clip.height) / 2)
                break
            }
            p = x.parent
        }
        if clip.isNull { clip = .zero }
        a.origin = origin
        a.clip = clip
        let bounds = CGRect(x: clip.minX - origin.x, y: clip.minY - origin.y, width: clip.width, height: clip.height)
        let l = a.layer
        if l.bounds != bounds { l.bounds = bounds }
        if l.position != clip.origin { l.position = clip.origin }
        if l.cornerRadius != radius { l.cornerRadius = radius }
        return true
    }

    func syncRaised(animation: Double) {
        guard !raised.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, a) in raised {
            if let e = a.element, e.rendered, placeRaised(a) { continue }
            raised[id] = nil
            Renderer.dropRaised(a.layer, animation: animation, fade: a.fade)
        }
        CATransaction.commit()
    }

    static func dropRaised(_ l: CALayer, animation: Double, fade: Double, content: CALayer? = nil, host: LoomPlatformView? = nil) {
        let holder = content ?? l
        let retiring = max(fade, (holder.sublayers ?? []).compactMap { $0.animation(forKey: "retire")?.duration }.max() ?? 0)
        if retiring > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + retiring + 0.02) {
                l.removeFromSuperlayer()
                host?.removeFromSuperview()
            }
            return
        }
        guard animation > 0, holder.sublayers?.isEmpty == false else {
            l.removeFromSuperlayer()
            host?.removeFromSuperview()
            return
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = l.presentation()?.opacity ?? l.opacity
        fade.toValue = 0
        fade.duration = animation
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            l.removeFromSuperlayer()
            host?.removeFromSuperview()
        }
        l.opacity = 0
        l.add(fade, forKey: "retire")
        CATransaction.commit()
    }

    func raisedFrame(_ l: CALayer, frame: CGRect) -> CGRect? {
        var x: CALayer? = l
        while let y = x {
            if y === root { return nil }
            for a in raised.values where a.layer === y {
                let r = l.convert(frame, to: a.layer).offsetBy(dx: a.origin.x, dy: a.origin.y)
                guard a.inScroll else { return r }
                return a.space?.convert(r, to: root)
            }
            for a in lowered.values where a.layer === y {
                return l.convert(frame, to: a.layer).offsetBy(dx: a.origin.x, dy: a.origin.y)
            }
            x = y.superlayer
        }
        return nil
    }

    func raisedHit(_ p: CGPoint, in top: CALayer) -> Bool {
        for a in raised.values where a.layer.superlayer === top {
            guard let e = a.element, e.rendered, a.clip.contains(p) else { continue }
            if Renderer.paintedHit(e, CGPoint(x: p.x - a.origin.x, y: p.y - a.origin.y)) { return true }
        }
        return false
    }

    static func paintedHit(_ e: Element, _ p: CGPoint) -> Bool {
        let s = e.style
        if s.hitThrough || s.hidden || s.opacity <= 0 { return false }
        if e.kind.isTransparent { return e.children.contains { paintedHit($0, p) } }
        var p = p
        if e.hitFlags & LoomView.hitPosed != 0 {
            guard let q = LoomView.unpose(e, p) else { return false }
            p = q
        }
        let f = e.frame
        if s.clip && !f.contains(p) { return false }
        let inner = CGPoint(x: p.x - f.minX, y: p.y - f.minY)
        if e.children.contains(where: { paintedHit($0, inner) }) { return true }
        guard f.contains(p) else { return false }
        return paintsItself(e)
    }

    static func paintsItself(_ e: Element) -> Bool {
        let s = e.style
        switch e.kind {
        case .spacer:
            return false
        case .vstack, .hstack, .zstack, .list, .hlist, .grid, .wrap, .fits:
            return s.background != nil || s.borderWidth > 0 || s.shadow > 0 || s.hasEffects || s.onTap != nil
        default:
            return true
        }
    }
}

extension LoomView {
    func raisedLayerHost() -> CALayer? {
        if let v = raisedView { return v.content }
        let v = LoomRaisedView(frame: bounds)
        v.owner = self
        v.fit(bounds)
        raisedView = v
        addSubview(v)
        return v.content
    }

    func syncRaisedView(animation: Double) {
        renderer.syncRaised(animation: animation)
        if !scrollRaisedViews.isEmpty { pruneScrollRaisedViews(retry: true) }
        guard let v = raisedView else { return }
        if renderer.raised.isEmpty {
            if pruneRaisedView() { return }
            schedulePrune(after: animation, tries: 20)
        }
        v.fit(bounds)
        raiseAboveNatives()
    }

    private func schedulePrune(after delay: Double, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.05) { [weak self] in
            guard let self, self.raisedView != nil, self.renderer.raised.isEmpty, !self.pruneRaisedView(), tries > 0 else { return }
            self.schedulePrune(after: 0.1, tries: tries - 1)
        }
    }

    @discardableResult
    func pruneRaisedView() -> Bool {
        guard let v = raisedView, renderer.raised.isEmpty, v.subviews.isEmpty, (v.content.sublayers ?? []).isEmpty else { return raisedView == nil }
        v.removeFromSuperview()
        raisedView = nil
        return true
    }

    func raiseAboveNatives() {
        guard let v = raisedView, v.superview === self else { return }
        let lift = subviews.last { $0 is LoomLiftView }
        if let lift {
            guard let i = subviews.firstIndex(of: v), let j = subviews.firstIndex(of: lift), i != j - 1 else { return }
            addSubview(v, positioned: .below, relativeTo: lift)
        } else if subviews.last !== v {
            addSubview(v, positioned: .above, relativeTo: nil)
        }
    }

    func raisedParent(for e: Element) -> LoomPlatformView? {
        guard !renderer.raised.isEmpty, raisedView != nil || !scrollRaisedViews.isEmpty else { return nil }
        var p: Element? = e
        while let x = p {
            if x.style.aboveNatives, let a = renderer.raised[ObjectIdentifier(x)] {
                if let v = raisedView, scrollRaisedViews.isEmpty { return v }
                let top = a.layer.superlayer
                if let v = raisedView, top === v.content { return v }
                return scrollRaisedViews.values.first { top === $0.content }
            }
            p = x.parent
        }
        return nil
    }

    func raisedScrollLayerHost(for x: Element) -> CALayer? {
        guard mediaFollowsScroll || hostedViewsFollowScroll, x.kind == .scroll, let s = x.renderObject as? ScrollLayer, !s.horizontal else { return nil }
        let id = ObjectIdentifier(x)
        if let v = scrollRaisedViews[id], v.superview != nil, v.space === s.content { return v.content }
        let container: LoomMediaScrollContainer
        if let c = mediaContainers[id] {
            container = c
        } else {
            container = LoomMediaScrollContainer(frame: .zero)
            container.document.followsRowOrder = liftedContentFollowsRow
            mediaContainers[id] = container
            addSubview(container)
            installMediaScrollOverlay(in: container)
        }
        placeScrollContainer(container, scroll: x, layer: s)
        scrollRaisedViews[id]?.removeFromSuperview()
        let v = LoomRaisedView(frame: container.document.bounds)
        v.owner = self
        v.scroll = x
        v.space = s.content
        v.fit(container.document.bounds)
        container.document.addSubview(v)
        scrollRaisedViews[id] = v
        return v.content
    }

    private func placeScrollContainer(_ c: LoomMediaScrollContainer, scroll x: Element, layer s: ScrollLayer) {
        if s.mirrorDocument !== c.document { s.mirrorDocument = c.document }
        c.place(frame: renderer.layerFrame(x, in: renderer.root) ?? .zero, content: s.content)
    }

    func placeScrollRaisedViews(_ placed: inout Set<ObjectIdentifier>) {
        for (id, v) in scrollRaisedViews {
            guard let c = mediaContainers[id], v.superview === c.document else { continue }
            if !placed.contains(id), let x = v.scroll, let s = x.renderObject as? ScrollLayer, s.superlayer != nil, s.content === v.space {
                placed.insert(id)
                placeScrollContainer(c, scroll: x, layer: s)
            }
            v.fit(c.document.bounds)
            if c.document.subviews.last !== v { c.document.addSubview(v, positioned: .above, relativeTo: nil) }
            if c.superview === self { keepAboveNatives(c) }
        }
    }

    private func keepAboveNatives(_ c: LoomPlatformView) {
        let ceiling = raisedView.flatMap { $0.superview === self ? $0 : nil } ?? subviews.first { $0 is LoomLiftView }
        if let ceiling {
            guard let i = subviews.firstIndex(of: c), let j = subviews.firstIndex(of: ceiling), i != j - 1 else { return }
            addSubview(c, positioned: .below, relativeTo: ceiling)
        } else if subviews.last !== c {
            addSubview(c, positioned: .above, relativeTo: nil)
        }
    }

    func pruneScrollRaisedViews(retry: Bool) {
        var waiting = false
        for (id, v) in scrollRaisedViews {
            guard !renderer.raised.values.contains(where: { $0.layer.superlayer === v.content }) else { continue }
            guard v.subviews.isEmpty, (v.content.sublayers ?? []).isEmpty else {
                waiting = true
                continue
            }
            v.removeFromSuperview()
            scrollRaisedViews[id] = nil
        }
        guard waiting, retry else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.pruneScrollRaisedViews(retry: false)
        }
    }

    func adoptDepartingAttachmentRaised(_ pass: LoomAnchoredPass) {
        guard !pass.attachmentDepartures.isEmpty,
              let document = mediaContainers[ObjectIdentifier(pass.scroll)]?.document else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for (ghost, _) in pass.attachmentDepartures {
            for (id, anchor) in renderer.scrollRaised where anchor.scroll === pass.scroll {
                guard let placement = anchor.attachmentLayer, Renderer.reaches(placement, ghost.layer) else { continue }
                let proxyAlpha: Float = anchor.attachmentProxy.map { Float($0.view.alphaValue) } ?? 1
                let combinedOpacity: Float = (anchor.layer.presentation()?.opacity ?? anchor.layer.opacity) * proxyAlpha
                let proxyView = anchor.attachmentProxy?.view
                anchor.attachmentProxy?.detach()
                anchor.attachmentProxy = nil
                if let element = anchor.element {
                    renderer.parkScrollWindowRows([element], source: anchor.hostLayer, in: anchor.hostLayer)
                }
                if ghost.adoptRaised(anchor, in: document, opacity: combinedOpacity) {
                    renderer.scrollRaised[id] = nil
                }
                proxyView?.removeFromSuperview()
            }
        }
    }
}
