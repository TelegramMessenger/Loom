import Foundation
import LoomCore
import LoomCoreAnimation

extension LoomLayer {
    func noteFollowable(_ animation: CAAnimation, forKey key: String) {
        guard key != LoomGlassTouch.key, key != LoomView.pressScaleKey, !key.hasPrefix("loom.reveal."),
              LoomNativeFollow.isFollowable(animation, paths: LoomNativeFollow.layerPaths, repeating: true) else { return }
        if followStamps.count > 8 { followStamps = followStamps.filter { self.animation(forKey: $0.key) != nil } }
        followStamps[key] = LoomNativeFollow.stamp()
        followHub?.note(self)
    }

    func forgetFollowable(forKey key: String) -> Bool {
        guard !followStamps.isEmpty, followStamps.removeValue(forKey: key) != nil else { return false }
        return animation(forKey: key) != nil
    }

    func forgetAllFollowable() -> Bool {
        guard !followStamps.isEmpty else { return false }
        let attached = followStamps.keys.contains { animation(forKey: $0) != nil }
        followStamps.removeAll()
        return attached
    }
}

extension LoomView {
    static func drawsAppear(_ e: Element) -> Bool {
        guard let layer = e.renderObject as? LoomLayer, layer.animationKeys() != nil else { return false }
        return layer.animation(forKey: "appear") != nil || layer.animation(forKey: "appearOpacity") != nil
    }

    func noteFollowCandidate(_ id: ObjectIdentifier, _ control: LoomNativeControl) {
        guard rustPage?.slotFollowers.contains(id) != true, control.followsAncestorMotion || control.followsAncestorOpacity else { return }
        renderer.followHub.active = true
        renderer.followHub.pending.insert(id)
    }

    func suppressFollow(_ id: ObjectIdentifier, for duration: Double) {
        guard duration > 0, rustPage?.slotFollowers.contains(id) != true else { return }
        followSuppressed[id] = LoomNativeFollow.now() + duration + 0.05
        renderer.followHub.pending.insert(id)
    }

    func leavesVisibly(_ host: LoomHost) -> Bool {
        guard let view = host.appKitView else { return false }
        if view.superview === self { return true }
        if let raised = view.superview as? LoomRaisedView, raised.owner === self { return true }
        guard let document = view.superview as? LoomMediaScrollContainer.Document, let container = document.superview as? LoomMediaScrollContainer else { return false }
        return view.frame.offsetBy(dx: document.frame.minX, dy: document.frame.minY).intersects(container.bounds)
    }

    func dropFollowMirrors(_ host: LoomHost, live: Set<ObjectIdentifier>) {
        guard let layer = host.appKitView?.layer, followedTargets.contains(layer),
              !natives.contains(where: { live.contains($0.key) && $0.value.view === host }) else { return }
        followedTargets.apply(LoomFollowedAnimations(), to: layer, ownsFilters: layer is LoomLayer)
    }

    func followStaticOpacity(_ control: LoomNativeControl, _ e: Element, _ container: LoomMediaScrollContainer?, level: Float? = nil) {
        let view = control.view
        if view.layer == nil { view.wantsLayer = true }
        guard runtime.hasOpacity || runtime.document.hasScrollPaths else {
            followedOpacity.reset(view)
            return
        }
        var product = level ?? Float(e.style.opacity), x = e.parent
        while let y = x {
            if let container, y.kind == .scroll, mediaContainers[ObjectIdentifier(y)] === container { break }
            product *= Float(y.style.opacity)
            x = y.parent
        }
        followedOpacity.apply(product, to: view)
    }

    private func touches(_ e: Element, _ dirty: Set<ObjectIdentifier>) -> Bool {
        var x: Element? = e
        while let y = x {
            if let layer = y.renderObject as? LoomLayer, dirty.contains(ObjectIdentifier(layer)) { return true }
            x = y.parent
        }
        return false
    }

    func syncNativeMotion() {
        let hub = renderer.followHub
        guard !natives.isEmpty else {
            hub.deactivate()
            return
        }
        if !renderer.raised.isEmpty { hub.active = true }
        guard hub.hasWork else { return }
        hub.walks += 1
        var dirty = Set<ObjectIdentifier>(), pending = Set<ObjectIdentifier>()
        swap(&dirty, &hub.dirty)
        swap(&pending, &hub.pending)
        let now = LoomNativeFollow.now()
        var processed: [ObjectIdentifier: Int] = [:]
        for (id, control) in natives where rustPage?.slotFollowers.contains(id) != true {
            guard let e = controlElements[id], e.kind == .media, let superview = control.view.superview else { continue }
            let document = superview as? LoomMediaScrollContainer.Document
            guard superview === self || document != nil else { continue }
            if !pending.contains(id) {
                let mirrored = control.view.layer.map { followedTargets.contains($0) } ?? false
                    || (document?.superview?.layer).map { followedTargets.contains($0) } ?? false
                guard mirrored || (!dirty.isEmpty && touches(e, dirty)) else { continue }
                hub.dirtyWalks += 1
            }
            let opacity = control.followsAncestorOpacity
            let motion = control.followsAncestorMotion
            let framed = control is LoomHostFramedControl
            guard motion || opacity || !framed else { continue }
            let pressed = pressedGlass[id] != nil
            var transforms = motion && !pressed
            var ownOnly = false
            if let until = followSuppressed[id] {
                if until > now {
                    ownOnly = transforms
                    transforms = false
                } else {
                    followSuppressed[id] = nil
                }
            }
            let paths = transforms ? (opacity ? LoomNativeFollow.layerPaths : LoomNativeFollow.nativeMotionPaths) : (opacity ? LoomNativeFollow.opacityPaths : LoomNativeFollow.none)
            var appearing: Element?
            if runtime.hasTransitions, document == nil || (opacity && LoomView.drawsAppear(e)) {
                var x: Element? = e
                while let y = x, appearing == nil {
                    let transition = y.style.transition
                    if !transition.isEmpty && transition.contains("|") { appearing = y }
                    x = y.parent
                }
            }
            var stop: ObjectIdentifier?
            if let container = document?.superview as? LoomMediaScrollContainer {
                var x = e.parent
                while let y = x {
                    if y.kind == .scroll, mediaContainers[ObjectIdentifier(y)] === container {
                        stop = ObjectIdentifier(y)
                        break
                    }
                    x = y.parent
                }
                guard let stop, let scroll = x else { continue }
                let want = (transforms ? 1 : 0) | (opacity ? 2 : 0)
                let seen = processed[stop] ?? 0
                if seen & want != want, let containerLayer = container.layer, let space = containerLayer.superlayer ?? container.superview?.layer {
                    let union = seen | want
                    processed[stop] = union
                    let unionTransforms = union & 1 != 0, unionOpacity = union & 2 != 0
                    let unionPaths = unionTransforms ? (unionOpacity ? LoomNativeFollow.layerPaths : LoomNativeFollow.nativeMotionPaths) : (unionOpacity ? LoomNativeFollow.opacityPaths : LoomNativeFollow.none)
                    let outer = followedMotion(from: scroll, until: nil, target: LoomFollowTarget(layer: containerLayer, space: space), own: nil, appearing: nil, paths: unionPaths, transforms: unionTransforms, opacity: unionOpacity)
                    followedTargets.apply(outer.animations, to: containerLayer, ownsFilters: containerLayer is LoomLayer)
                    if unionOpacity {
                        var previous = container.followedOpacity
                        LoomFollowedOpacity.apply(outer.opacity, to: containerLayer, previous: &previous)
                        container.followedOpacity = previous
                    }
                }
            }
            if control.view.layer == nil, motion || opacity { control.view.wantsLayer = true }
            guard let layer = control.view.layer, let space = layer.superlayer ?? superview.layer else { continue }
            let target = LoomFollowTarget(layer: layer, space: space)
            let followed = followedMotion(from: e, until: stop, target: target, own: e, appearing: appearing, paths: pressed ? LoomNativeFollow.none : paths, transforms: transforms, opacity: opacity)
            var animations = followed.animations
            if ownOnly, let parent = e.parent {
                let own = followedMotion(from: e, until: ObjectIdentifier(parent), target: target, own: e, appearing: appearing, paths: LoomNativeFollow.nativeMotionPaths, transforms: true, opacity: false)
                animations.merge(own.animations)
            }
            followedTargets.apply(animations, to: layer, ownsFilters: layer is LoomLayer)
            if let owners = clipOwners[id], !owners.isEmpty {
                let motionPaths = pressed || !transforms ? LoomNativeFollow.none : LoomNativeFollow.transformPaths
                var inner = LoomFollowedAnimations()
                var mask = layer.mask
                for owner in owners {
                    guard let current = mask, current.name == LoomNativeFollow.clipMaskName else { break }
                    let below = followedMotion(from: e, until: owner, target: target, own: e, appearing: appearing, paths: motionPaths, transforms: transforms, opacity: false).animations
                    followedTargets.apply(below.excluding(inner).countered(flipped: layer.isGeometryFlipped), to: current, ownsFilters: current is LoomLayer)
                    inner = below
                    mask = current.mask
                }
            }
            if opacity { followedOpacity.apply(followed.opacity, to: control.view) }
        }
        if !renderer.raised.isEmpty { syncRaisedMotion(dirty: dirty) }
    }

    private func syncRaisedMotion(dirty: Set<ObjectIdentifier>) {
        for anchor in renderer.raised.values {
            guard let e = anchor.element, e.rendered, let parent = e.parent else { continue }
            let target: LoomFollowTarget
            var stop: ObjectIdentifier?
            if anchor.inScroll {
                guard let scrollSpace = anchor.space else { continue }
                target = LoomFollowTarget(layer: anchor.layer, space: scrollSpace)
                var x: Element? = parent
                while let y = x {
                    if let scroll = y.renderObject as? ScrollLayer, scroll.content === scrollSpace {
                        stop = ObjectIdentifier(y)
                        break
                    }
                    x = y.parent
                }
                guard stop != nil else { continue }
            } else {
                target = LoomFollowTarget(layer: anchor.layer, space: content)
            }
            guard followedTargets.contains(anchor.layer) || touches(parent, dirty) else { continue }
            let followed = followedMotion(from: parent, until: stop, target: target, own: nil, appearing: nil,
                                          paths: LoomNativeFollow.transformPaths, transforms: true, opacity: false)
            followedTargets.apply(followed.animations, to: anchor.layer, ownsFilters: anchor.layer is LoomLayer)
        }
    }

    private func skipsAppear(_ key: String, _ element: Element, _ own: Element?, _ appearing: Element?) -> Bool {
        (key == "appear" || key == "appearOpacity") && (element === own || element === appearing)
    }

    private func followedMotion(from start: Element, until stop: ObjectIdentifier?, target: LoomFollowTarget, own: Element?, appearing: Element?, paths: Set<String>, transforms: Bool, opacity: Bool) -> (animations: LoomFollowedAnimations, opacity: Float) {
        let readsOpacity = opacity && runtime.hasOpacity
        var levels = LoomFollowedLevels()
        var animatedLayer: ObjectIdentifier?
        var hasStamps = false
        var x: Element? = start
        while let element = x {
            if let stop, ObjectIdentifier(element) == stop { break }
            x = element.parent
            let level = readsOpacity ? (element.renderObject as? FieldLayer)?.mediaLevel ?? Float(element.style.opacity) : 1
            guard let source = element.renderObject as? LoomLayer else {
                levels.add(level)
                continue
            }
            if !source.followStamps.isEmpty { hasStamps = true }
            if levels.add(level, moves: opacity && !source.followStamps.isEmpty && animatesOpacity(source, element, own, appearing)) {
                animatedLayer = ObjectIdentifier(source)
            }
        }
        guard hasStamps, !paths.isEmpty else { return (LoomFollowedAnimations(), levels.rest) }
        var desired = LoomFollowedAnimations()
        x = start
        while let element = x {
            if let stop, ObjectIdentifier(element) == stop { break }
            x = element.parent
            guard let source = element.renderObject as? LoomLayer else { continue }
            var tag: String?
            for (key, stamp) in source.followStamps where !skipsAppear(key, element, own, appearing) {
                guard let animation = source.animation(forKey: key), key == LoomNativeFollow.matchedPositionKey || LoomNativeFollow.isFollowable(animation, paths: LoomNativeFollow.layerPaths, repeating: element === own) else { continue }
                if LoomNativeFollow.animates(animation, "opacity"), animatedLayer != ObjectIdentifier(source) { continue }
                let mirrors: LoomFollowedAnimations
                if key == LoomNativeFollow.matchedPositionKey {
                    guard transforms else { continue }
                    mirrors = LoomNativeFollow.matchedMirrors(position: animation, size: source.animation(forKey: LoomNativeFollow.matchedSizeKey), source: source, target: target, stamp: stamp)
                } else {
                    mirrors = LoomNativeFollow.mirrors(of: animation, from: source, to: target, stamp: stamp, paths: paths, opacityFactor: levels.still, repeating: element === own)
                }
                guard !mirrors.isEmpty else { continue }
                let name = tag ?? String(UInt(bitPattern: ObjectIdentifier(source).hashValue), radix: 36)
                tag = name
                let prefix = "\(LoomNativeFollow.keyPrefix)\(name).\(key).\(stamp.serial)"
                desired.merge(mirrors.prefixed(prefix))
            }
        }
        return (desired, levels.rest)
    }

    private func animatesOpacity(_ source: LoomLayer, _ element: Element, _ own: Element?, _ appearing: Element?) -> Bool {
        for (key, _) in source.followStamps where !skipsAppear(key, element, own, appearing) {
            if let animation = source.animation(forKey: key), LoomNativeFollow.isFollowable(animation, paths: LoomNativeFollow.layerPaths, repeating: element === own), LoomNativeFollow.animates(animation, "opacity") { return true }
        }
        return false
    }
}

extension LoomView {
    static let pressFollowKey = "loom.pressFollow"

    func followPress(of pressed: Element, layer host: LoomHostLayer) {
        guard !natives.isEmpty, let source = host.appKitLayer, source.animation(forKey: LoomView.pressScaleKey) != nil else { return }
        for (id, control) in natives where control.followsAncestorMotion {
            guard let e = controlElements[id], e.kind == .media, e.isDescendant(of: pressed), let superview = control.view.superview,
                  superview === self || superview is LoomMediaScrollContainer.Document else { continue }
            if control.view.layer == nil { control.view.wantsLayer = true }
            guard let layer = control.view.layer, let space = layer.superlayer ?? superview.layer else { continue }
            LoomNativeFollow.followPress(LoomView.pressScaleKey, from: source, on: LoomFollowTarget(layer: layer, space: space), mirrorKey: LoomView.pressFollowKey)
        }
    }

    func hasStaticScale(from start: Element) -> Bool {
        var x: Element? = start
        while let element = x {
            let style = element.style
            if style.scale != 1 || style.scaleX != 1 || style.scaleY != 1 { return true }
            x = element.parent
        }
        return false
    }

    func mediaContainerFrame(_ scroll: Element) -> CGRect {
        if nativesFollowAncestorScale, hasStaticScale(from: scroll) { return unposedFrameInRoot(scroll) }
        if let page = rustPage, page.isLive, let frame = page.shownFrame(of: scroll) ?? page.inputFrame(scroll) { return frame }
        guard let layer = layer(of: scroll), layer.superlayer != nil else { return .zero }
        return layer.convert(layer.bounds, to: content)
    }

    func applyContainerScale(_ container: LoomMediaScrollContainer, scroll: Element) {
        if nativesFollowAncestorScale { applyStaticScale(hasStaticScale(from: scroll) ? scroll : nil, to: container) }
    }

    func applyStaticScale(_ start: Element?, to host: LoomHost) {
        guard let layer = host.appKitView?.layer else { return }
        var scale = LoomFollowScale()
        if let space = layer.superlayer {
            let target = LoomFollowTarget(layer: layer, space: space)
            var x = start
            while let element = x {
                x = element.parent
                let style = element.style
                let sx = style.scale * style.scaleX, sy = style.scale * style.scaleY
                guard sx != 1 || sy != 1, let source = element.renderObject as? LoomLayer, let geometry = LoomFollowGeometry(source: source, target: target) else { continue }
                scale.add(x: sx, y: sy, geometry: geometry)
            }
        }
        scale.apply(to: layer)
    }
}
