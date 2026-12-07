import LoomPlatform
import LoomCore

final class LoomKeyedRowGhost {
    static let entranceKey = "loom.keyedRow.enter"
    let layer = CALayer()
    let content: CALayer
    let curve: LoomCurve
    let clock: CFTimeInterval
    private var parentSpaces: [ObjectIdentifier: CALayer] = [:]
    private var nativeHost: LoomPresentationHost?
    private var nativeControls: [LoomNativeControl] = []

    init(content: CALayer, curve: LoomCurve, at clock: CFTimeInterval) {
        self.content = content
        self.curve = curve
        self.clock = clock
    }

    func mount() {
        layer.name = "loom.keyedRow.ghost"
        layer.actions = LoomSwipeSession.noActions
        layer.anchorPoint = .zero
        // Draw over live rows while leaving z = 1 for the scroll layer's sticky pins.
        layer.zPosition = 0.5
        layer.allowsGroupOpacity = true
        content.addSublayer(layer)
    }

    private func space(for parent: CALayer) -> CALayer {
        let id = ObjectIdentifier(parent)
        if let space = parentSpaces[id] { return space }
        let space = CALayer()
        space.anchorPoint = .zero
        // Convert within one tree. Mixing a presentation layer with the model tree
        // gives the wrong origin when the scroll content has a running trajectory.
        if let from = parent.presentation(), let to = content.presentation() {
            space.position = from.convert(.zero as CGPoint, to: to)
        } else {
            space.position = parent.convert(.zero as CGPoint, to: content)
        }
        layer.addSublayer(space)
        parentSpaces[id] = space
        return space
    }

    func adopt(_ child: CALayer, keepsRevealGeometry: Bool = false, samplePresentation: Bool = true) {
        guard let parent = child.superlayer else { return }
        let space = space(for: parent)
        let presented = child.presentation()
        let opacity = samplePresentation ? Self.sampleOpacity(child, at: clock) : child.opacity
        if !keepsRevealGeometry {
            let position = presented?.position ?? child.position
            let bounds = presented?.bounds ?? child.bounds
            for key in child.animationKeys() ?? [] {
                guard let property = child.animation(forKey: key) as? CAPropertyAnimation else { continue }
                if let path = property.keyPath, path == "opacity" || path.hasPrefix("position") || path.hasPrefix("bounds") {
                    child.removeAnimation(forKey: key)
                }
            }
            child.position = position
            child.bounds = bounds
        }
        child.removeAnimation(forKey: Self.entranceKey)
        if child.animation(forKey: "loom.reveal.opacity") == nil { child.opacity = opacity }
        space.addSublayer(child)
    }

    func adopt(_ control: LoomNativeControl, in document: LoomMediaScrollContainer.Document?, opacity: Float? = nil) -> Bool {
        let view = control.view
        guard let backing = view.backingLayer, let parent = backing.superlayer, !view.isHidden else { return false }
        let opacity = opacity ?? Self.sampleOpacity(backing, at: clock)
        let frame = backing.presentation()?.frame ?? backing.frame
        if let document, view.superview === document {
            let host: LoomPresentationHost
            if let nativeHost {
                host = nativeHost
            } else {
                host = LoomPresentationHost(frame: document.bounds)
                #if os(iOS)
                host.accessibilityElementsHidden = true
                #else
                host.setAccessibilityChildren([])
                #endif
                host.backingLayer?.allowsGroupOpacity = true
                document.addMedia(host)
                self.nativeHost = host
            }
            let revealKey = "loom.reveal.nativePosition"
            let reveal = backing.animation(forKey: revealKey)
            let modelX = view.frame.minX
            for key in backing.animationKeys() ?? [] {
                guard let path = (backing.animation(forKey: key) as? CAPropertyAnimation)?.keyPath,
                      path == "opacity" || path.hasPrefix("position") || path.hasPrefix("bounds") else { continue }
                backing.removeAnimation(forKey: key)
            }
            backing.removeAnimation(forKey: Self.entranceKey)
            host.addSubview(view)
            view.frame = CGRect(x: reveal == nil ? frame.minX : modelX, y: frame.minY, width: frame.width, height: frame.height)
            backing.opacity = opacity
            if let reveal { backing.add(reveal, forKey: revealKey) }
            nativeControls.append(control)
        } else {
            guard let image = LoomCardFlip.snapshot(backing) else { return false }
            let snapshot = CALayer()
            snapshot.frame = frame
            snapshot.opacity = opacity
            snapshot.contents = image
            snapshot.contentsScale = backing.contentsScale
            space(for: parent).addSublayer(snapshot)
            view.removeFromSuperview()
        }
        return true
    }

    func ownsRaised(_ child: CALayer) -> Bool {
        guard let foreground = nativeHost?.foreground else { return false }
        return Renderer.reaches(child, foreground)
    }

    func adoptRaised(_ anchor: LoomRaisedAnchor, in document: LoomMediaScrollContainer.Document?, opacity: Float? = nil) -> Bool {
        guard let document, anchor.layer.superlayer != nil else { return false }
        let host: LoomPresentationHost
        if let nativeHost {
            host = nativeHost
        } else {
            host = LoomPresentationHost(frame: document.bounds)
            #if os(iOS)
            host.accessibilityElementsHidden = true
            #else
            host.setAccessibilityChildren([])
            #endif
            host.backingLayer?.allowsGroupOpacity = true
            document.addMedia(host, attachment: anchor.isAttachment)
            self.nativeHost = host
        }
        if host.foreground.frame != host.bounds { host.foreground.frame = host.bounds }
        let target = anchor.layer
        let presented = target.presentation()
        let alpha = opacity ?? Self.sampleOpacity(target, at: clock)
        let position = presented?.position ?? target.position
        let bounds = presented?.bounds ?? target.bounds
        let transform = presented?.transform ?? target.transform
        target.removeAllAnimations()
        target.position = position
        target.bounds = bounds
        target.transform = transform
        target.opacity = alpha
        host.foreground.addSublayer(target)
        return true
    }

    func syncNativePosition() {
        guard let host = nativeHost, host.frame.origin != layer.position else { return }
        host.setFrameOrigin(layer.position)
    }

    func fade(using projection: ((CALayer) -> Void)? = nil, completion: @escaping () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [self] in
            completion()
            layer.removeFromSuperlayer()
            nativeHost?.removeFromSuperview()
            nativeHost = nil
            nativeControls.removeAll()
        }
        for target in [layer, nativeHost?.backingLayer].compactMap({ $0 }) {
            target.opacity = 0
            if let projection {
                projection(target)
            } else {
                let fade = curve.animation(keyPath: "opacity", from: 1, to: 0)
                fade.beginTime = target.convertTime(clock, from: nil)
                target.add(fade, forKey: "retire")
            }
        }
        CATransaction.commit()
    }

    static func insert(_ layer: CALayer, curve: LoomCurve, at now: CFTimeInterval) {
        let fade = curve.animation(keyPath: "opacity", from: 0, to: layer.opacity)
        fade.beginTime = layer.convertTime(now, from: nil)
        layer.add(fade, forKey: entranceKey)
    }

    static func sampleOpacity(_ layer: CALayer, at now: CFTimeInterval, key: String = entranceKey) -> Float {
        if let entrance = layer.animation(forKey: key) {
            var elapsed = layer.convertTime(now, from: nil) - entrance.beginTime
            let animation: CAAnimation
            if let group = entrance as? CAAnimationGroup, let child = group.animations?.first {
                elapsed -= child.beginTime
                animation = child
            } else {
                animation = entrance
            }
            if let alpha = (animation as? CABasicAnimation)?.toValue as? NSNumber {
                return alpha.floatValue * Float(max(0, min(1, LoomResidualCurve.progress(animation, elapsed: elapsed))))
            }
        }
        return layer.presentation()?.opacity ?? layer.opacity
    }
}

extension LoomView {
    func prepareKeyedRowGhosts(_ removals: [(list: Element, row: Element)], curve: LoomCurve, at now: CFTimeInterval) -> [ObjectIdentifier: LoomKeyedRowGhost] {
        guard !removals.isEmpty else { return [:] }
        var ghosts: [ObjectIdentifier: LoomKeyedRowGhost] = [:]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        func hasProjection(_ element: Element) -> Bool {
            if (element.renderObject as? CALayer)?.superlayer != nil ||
                (element.kind == .media && nativeControl(for: element)?.view.superview != nil) { return true }
            return element.children.contains(where: hasProjection)
        }
        for (list, row) in removals {
            guard let (scroll, _) = verticalListTop(list), let scrollLayer = scroll.renderObject as? ScrollLayer,
                  scrollLayer.superlayer != nil else { continue }
            let rowID = ObjectIdentifier(row)
            guard ghosts[rowID] == nil, hasProjection(row) else { continue }
            let ghost = LoomKeyedRowGhost(content: scrollLayer.content, curve: curve, at: now)
            ghost.mount()
            for other in takeKeyedRowRevealLayers(row, at: now) { ghost.adopt(other, keepsRevealGeometry: true) }
            let document = mediaContainers[ObjectIdentifier(scroll)]?.document
            row.forEachDescendant { element in
                guard element.kind == .media, let control = nativeControl(for: element),
                      !(control is LoomHostFramedControl), ghost.adopt(control, in: document) else { return }
                releaseKeyedRowNative(element)
            }
            if liftedContentFollowsRow, !renderer.scrollRaised.isEmpty {
                row.forEachDescendant { element in
                    guard element.attachmentSpec == nil else { return }
                    let id = ObjectIdentifier(element)
                    guard let anchor = renderer.scrollRaised[id], anchor.scroll === scroll, !anchor.isAttachment else { return }
                    if ghost.adoptRaised(anchor, in: document) {
                        renderer.scrollRaised[id] = nil
                    }
                }
            }
            ghosts[rowID] = ghost
            keyedRowGhosts.append(ghost)
        }
        return ghosts
    }

    func fadeInsertedKeyedRows(_ insertions: [(list: Element, keys: Set<Value>)], curve: LoomCurve, at now: CFTimeInterval) {
        var applied: Set<ObjectIdentifier> = []
        func fade(_ layer: CALayer) {
            guard layer.superlayer != nil, applied.insert(ObjectIdentifier(layer)).inserted else { return }
            LoomKeyedRowGhost.insert(layer, curve: curve, at: now)
        }
        func visit(_ element: Element, insideLayer: Bool = false) {
            if liftedContentFollowsRow, element.attachmentSpec != nil { return }
            if liftedContentFollowsRow, let anchor = renderer.scrollRaised[ObjectIdentifier(element)], !anchor.isAttachment {
                fade(anchor.layer)
                return
            }
            let layer = element.renderObject as? CALayer
            if !insideLayer, let layer { fade(layer) }
            if element.kind == .media, let view = nativeControl(for: element)?.view, let backing = view.backingLayer { fade(backing) }
            for child in element.children { visit(child, insideLayer: insideLayer || layer?.superlayer != nil) }
        }
        for (list, keys) in insertions where runtime.usesStructuralRowFades(list) {
            for row in list.children where keys.contains(row.key) { visit(row) }
        }
    }
}
