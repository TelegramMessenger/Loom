import LoomCore
import LoomPlatform

struct LoomAttachmentMotion {
    let times: [CFTimeInterval]
    let offsets: [CGFloat]
    let interpolates: Bool
    let glides: Bool
}

public struct LoomAttachmentState: Equatable {
    public var id: Value
    public var distance: CGFloat
    public var height: CGFloat
    public var parked: Bool
    public var flashing: Bool
}

public protocol LoomAttachmentObserving: LoomNativeControl {
    func attachmentChanged(_ state: LoomAttachmentState)
}

final class LoomAttachmentLayer: CALayer {
    static let positionKey = "loom.attach.position"
    weak var element: Element?
    var spec: LoomAttachSpec?
    var solve: LoomAttachmentSolve?
    var state: LoomAttachmentState?
    var drivesVisibility = false
    var members: [[Int]: Native] = [:]

    final class Native {
        weak var element: Element?
        weak var control: LoomNativeControl?
        var reported: LoomAttachmentState?
        var frame: CGRect?

        init(_ element: Element, control: LoomNativeControl) {
            self.element = element
            self.control = control
        }
    }

    func place(at y: CGFloat) {
        let delta = y - position.y
        guard delta != 0 else { return }
        position.y = y
        for member in members.values {
            guard member.element != nil, let control = member.control else { continue }
            if let frame = member.frame {
                let shifted = frame.offsetBy(dx: 0, dy: delta)
                member.frame = shifted
                if let framed = control as? LoomHostFramedControl {
                    framed.slotChanged(shifted)
                } else if control.view.frame != shifted {
                    control.view.frame = shifted
                }
            }
        }
    }

    func report(to native: Native, scale: CGFloat) {
        guard native.element != nil, let state, let observer = native.control as? LoomAttachmentObserving else { return }
        if let last = native.reported, last.id == state.id, last.parked == state.parked, last.flashing == state.flashing,
           abs(last.distance - state.distance) * scale < 1, abs(last.height - state.height) * scale < 1 { return }
        native.reported = state
        observer.attachmentChanged(state)
    }

    func sample(offset: CGFloat, scale: CGFloat, idle: LoomAttachmentIdle?) {
        guard let spec, let solve, let element else { return }
        let height = element.frame.height
        let distance = solve.distance(atOffset: offset)
        let previous = state
        let options = LoomAttachmentIdleSpec(spec.idle)
        let flashing = options.flatMap { idle?.flashing(for: $0) } ?? true
        state = LoomAttachmentState(id: spec.id, distance: distance, height: height,
                                    parked: height > 0 && distance / height >= spec.parkedAt, flashing: flashing)
        updateVisibility(from: previous, idle: options)
        for member in members.values { report(to: member, scale: scale) }
    }

    func copyPositionTrack(to layer: CALayer, sharesClock: Bool = false) {
        guard let animation = animation(forKey: Self.positionKey)?.copy() as? CAAnimation else {
            layer.removeAnimation(forKey: Self.positionKey)
            return
        }
        animation.beginTime = sharesClock ? layer.convertTime(animation.beginTime, from: self)
            : layer.convertTime(convertTime(animation.beginTime, to: nil), from: nil)
        layer.add(animation, forKey: Self.positionKey)
    }

    func setPositionTrack(_ animation: CAKeyframeAnimation?, reference: CGFloat, sharesClock: Bool = false) {
        guard let solve else { return }
        place(at: solve.y(atOffset: reference))
        if let animation {
            add(animation, forKey: Self.positionKey)
        } else {
            removeAnimation(forKey: Self.positionKey)
        }
        for member in members.values {
            if member.element != nil, let layer = member.control?.view.backingLayer {
                copyPositionTrack(to: layer, sharesClock: sharesClock)
            }
        }
    }
}

extension LoomView {
    public func attachmentState(id: Value, in scroll: Element) -> LoomAttachmentState? {
        guard let placement = (scroll.renderObject as? ScrollLayer)?.attachments[id], placement.element != nil else { return nil }
        return placement.state
    }

    struct AttachmentBand {
        let host: Int
        let spec: LoomAttachSpec
        let top: CGFloat
        let bottom: CGFloat
    }

    func attachmentBands(in list: Element, intersecting window: ClosedRange<CGFloat>) -> [AttachmentBand] {
        guard let metadata = list.attachmentRows, !metadata.isEmpty,
              list.offsetsValid, list.rowOffsets.count == list.rowCount, list.rowHeightList.count == list.rowCount else { return [] }
        let offsets = list.rowOffsets
        let heights = list.rowHeightList
        let estimate = list.rowHeightEstimate
        let runs = runtime.attachmentRuns(in: list)
        let ordered = (list.layoutParent?.style.spacing ?? 0) >= 0
        let trims = measuredMediaBandTrims
        func bottom(of index: Int) -> CGFloat {
            offsets[index] + (LayoutEngine.measured(heights[index]) ? heights[index] : estimate)
        }
        func trim(_ index: Int) -> CGFloat {
            if let trims, let row = list.lazyRows?[index] {
                let measured: CGFloat
                if let cached = trims.rows[row] {
                    measured = cached
                } else {
                    measured = trims.media.measuredTrim(in: row) ?? -1
                    trims.rows[row] = measured
                }
                if measured >= 0 { return measured }
            }
            return metadata[index]?.bandTrim ?? 0
        }
        var first = 0
        if ordered {
            var end = runs.count
            while first < end {
                let middle = (first + end) / 2
                let reach = runs[middle].reach
                if offsets.indices.contains(reach), bottom(of: reach) < window.lowerBound {
                    first = middle + 1
                } else {
                    end = middle
                }
            }
        }
        var bands: [AttachmentBand] = []
        for run in runs.dropFirst(first) {
            guard offsets.indices.contains(run.host), offsets.indices.contains(run.last) else { continue }
            let members = run.host...run.last
            let top = !ordered && run.spec.trimEdge == .top
                ? members.lazy.map { offsets[$0] }.min() ?? offsets[run.host] : offsets[run.host]
            if top > window.upperBound {
                if ordered { break }
                continue
            }
            let far = ordered ? bottom(of: run.last) : members.lazy.map(bottom).max() ?? top
            guard far >= window.lowerBound else { continue }
            var bandTop = top
            var bandBottom = far
            switch run.spec.trimEdge {
            case .none:
                break
            case .top:
                bandTop = LoomAttachmentSolve.trimmedTop(offsets: offsets, members: members, ordered: ordered, trim: trim)
            case .bottom:
                bandBottom = bottom(of: run.last) - trim(run.last)
                for index in (run.host..<run.last).reversed() {
                    let edge = bottom(of: index)
                    if ordered, edge <= bandBottom { break }
                    bandBottom = max(bandBottom, edge - trim(index))
                }
            }
            bands.append(AttachmentBand(host: run.host, spec: run.spec, top: bandTop, bottom: bandBottom))
        }
        return bands
    }

    func hasAttachmentLists(in scroll: Element) -> Bool {
        runtime.hasAttachmentLists && lazyLists(in: scroll).contains { $0.attachmentRows != nil }
    }

    func renderAttachments(in only: Element? = nil) {
        let scrolls = only.map { [$0] } ?? Array(renderer.scrolls.values)
        for scroll in scrolls {
            guard let layer = scroll.renderObject as? ScrollLayer else { continue }
            let lists = lazyLists(in: scroll)
            if layer.attachments.isEmpty, !lists.contains(where: { $0.attachmentRows != nil }) { continue }
            layer.attachmentView = self
            let offset = scroll.scrollOffset.y
            let margin = max(0, min(renderer.keepMargin, scroll.frame.height * 0.25))
            layer.attachmentViewport = (offset - margin)...(offset + margin)
            var represented: Set<Value> = []
            var order: [LoomAttachmentLayer] = []
            for list in lists {
                guard list.attachmentRows != nil, let (owner, top) = verticalListTop(list), owner === scroll,
                      let listElement = list.layoutParent else { continue }
                let height = scroll.frame.height
                let bands = attachmentBands(in: list, intersecting: attachmentRenderWindow(scroll, layer: layer, top: top))
                let x = listElement.style.padding.leading + attachmentListX(listElement, in: scroll)
                let width = max(0, listElement.frame.width - listElement.style.padding.horizontal)
                for band in bands where !represented.contains(band.spec.id) {
                    guard let row = list.lazyRows?[band.host],
                          let element = row.attachmentElements.first(where: { $0.attachmentSpec?.id == band.spec.id }) else { continue }
                    represented.insert(band.spec.id)
                    let placement = layer.attachmentLayer(for: band.spec.id)
                    let changedHost = placement.element !== element
                    if changedHost, let old = placement.element { renderer.detach(old) }
                    placement.element = element
                    placement.spec = band.spec
                    layoutEngine.placeAttachment(element, width: width)
                    let solve = LoomAttachmentSolve(bandTop: top + band.top, bandBottom: top + band.bottom,
                                                    height: element.frame.height, edge: band.spec.isBottom ? .bottom : .top,
                                                    floating: band.spec.floating, viewportHeight: height,
                                                    insetTop: scroll.contentInsetTop, insetBottom: scroll.contentInsetBottom)
                    let changedSolve = placement.solve != solve
                    placement.solve = solve
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    placement.position.x = x
                    if changedSolve || changedHost { layer.installAttachmentTrack(on: placement) }
                    if changedHost || !element.rendered || element.touched { renderer.renderAttachment(element, in: placement, fresh: changedHost) }
                    CATransaction.commit()
                    order.append(placement)
                }
            }
            layer.finishAttachmentRender(order, keeping: represented, renderer: renderer)
            if order.isEmpty {
                renderer.attachmentScrolls.remove(ObjectIdentifier(scroll))
            } else {
                renderer.attachmentScrolls.insert(ObjectIdentifier(scroll))
            }
            layer.stepAttachments(at: scroll.scrollOffset.y)
        }
    }

    private func attachmentRenderWindow(_ scroll: Element, layer: ScrollLayer, top: CGFloat) -> ClosedRange<CGFloat> {
        let height = scroll.frame.height
        var lo = scroll.scrollOffset.y - renderer.keepMargin
        var hi = scroll.scrollOffset.y + height + renderer.keepMargin
        if let reach = layer.glideAhead(at: scroll.scrollOffset.y) {
            lo = min(lo, reach.lowerBound)
            hi = max(hi, reach.upperBound + height)
        }
        if let trail = layer.activeTrail {
            lo = min(lo, trail.lowerBound)
            hi = max(hi, trail.upperBound + height)
        }
        return (lo - top)...(hi - top)
    }

    private func attachmentListX(_ list: Element, in scroll: Element) -> CGFloat {
        var x: CGFloat = 0
        var parent: Element? = list
        while let element = parent, element !== scroll {
            x += element.frame.minX
            parent = element.layoutParent
        }
        return x
    }

    func attachmentPlacement(for element: Element) -> (layer: LoomAttachmentLayer, path: [Int])? {
        guard !renderer.attachmentScrolls.isEmpty else { return nil }
        var root = element
        var path: [Int] = []
        while root.attachmentSpec == nil {
            guard let parent = root.parent, parent.kind != .scroll else { return nil }
            guard let index = parent.children.firstIndex(where: { $0 === root }) else { return nil }
            path.append(index)
            root = parent
        }
        guard let spec = root.attachmentSpec else { return nil }
        var ancestor = root.parent
        while let current = ancestor {
            if current.kind == .scroll {
                guard let placement = (current.renderObject as? ScrollLayer)?.attachments[spec.id],
                      placement.element === root else { return nil }
                return (placement, path)
            }
            ancestor = current.parent
        }
        return nil
    }
}

extension ScrollLayer {
    func attachmentLayer(for id: Value) -> LoomAttachmentLayer {
        if let existing = attachments[id] { return existing }
        if attachmentOverlay == nil {
            let overlay = CALayer()
            overlay.anchorPoint = .zero
            overlay.zPosition = CGFloat(Float.greatestFiniteMagnitude)
            content.addSublayer(overlay)
            attachmentOverlay = overlay
        }
        let layer = LoomAttachmentLayer()
        layer.anchorPoint = .zero
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull()]
        attachmentOverlay?.addSublayer(layer)
        attachments[id] = layer
        return layer
    }

    func finishAttachmentRender(_ order: [LoomAttachmentLayer], keeping ids: Set<Value>, renderer: Renderer) {
        for (id, layer) in attachments where !ids.contains(id) {
            if let element = layer.element { renderer.detach(element) }
            layer.removeFromSuperlayer()
            attachments[id] = nil
        }
        if order.isEmpty {
            attachmentOverlay?.removeFromSuperlayer()
            attachmentOverlay = nil
        } else if attachmentOverlay?.sublayers != order {
            attachmentOverlay?.sublayers = order
        }
    }

    func stepAttachments(at offset: CGFloat) {
        guard !attachments.isEmpty else { return }
        if let motion = programmaticScroll, motion.viewport != nil, motion.attachmentReference != -content.position.y {
            refreshAttachmentTracks()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for placement in attachments.values where placement.element != nil {
            if placement.animation(forKey: LoomAttachmentLayer.positionKey) == nil, let solve = placement.solve {
                placement.place(at: solve.y(atOffset: offset))
            }
            placement.sample(offset: offset, scale: max(1, contentsScale), idle: placement.spec?.idle != .null ? attachmentView?.attachmentIdle : nil)
        }
        CATransaction.commit()
    }

    func refreshAttachmentTracks() {
        guard !attachments.isEmpty else { return }
        if let motion = programmaticScroll, motion.viewport != nil { motion.attachmentReference = -content.position.y }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in attachments.values where layer.element != nil { installAttachmentTrack(on: layer) }
        CATransaction.commit()
    }

    func installAttachmentTrack(on placement: LoomAttachmentLayer) {
        guard let solve = placement.solve else { return }
        let reference = -content.position.y
        guard let track = attachmentMotion(reference: reference), let first = track.times.first,
              let last = track.times.last, last > first else {
            placement.setPositionTrack(nil, reference: reference)
            return
        }
        let animation = CAKeyframeAnimation(keyPath: "position")
        let composed = solve.composed(offsets: track.offsets, reference: reference)
        let values = track.interpolates ? composed[...] : composed.dropLast()
        animation.values = values.map { NSValue(point: CGPoint(x: 0, y: $0)) }
        animation.keyTimes = track.times.map { NSNumber(value: ($0 - first) / (last - first)) }
        animation.calculationMode = track.interpolates ? .linear : .discrete
        let sharesClock = programmaticScroll?.viewport != nil
        animation.beginTime = sharesClock ? placement.convertTime(first, from: content)
            : placement.convertTime(content.convertTime(first, to: nil), from: nil)
        animation.duration = last - first
        animation.isAdditive = true
        animation.fillMode = track.glides ? .both : .backwards
        animation.isRemovedOnCompletion = !track.glides
        placement.setPositionTrack(animation, reference: reference, sharesClock: sharesClock)
    }
}

struct LoomAttachmentPassSample {
    let layer: LoomAttachmentLayer
    let screenY: CGFloat
    let opacity: Float
    let solve: LoomAttachmentSolve?
}

extension LoomView {
    func committedAttachmentIDs(in scroll: Element) -> Set<Value> {
        var ids: Set<Value> = []
        for list in lazyLists(in: scroll) {
            guard let rows = list.attachmentRows else { continue }
            for row in rows.values {
                ids.formUnion(row.attachments.lazy.map(\.id))
            }
        }
        return ids
    }

    func captureAnchoredAttachments(_ pass: LoomAnchoredPass) {
        guard pass.viewport != nil, let layer = pass.oldLayer, pass.fullReplace == nil else { return }
        for (id, placement) in layer.attachments {
            let time = CACurrentMediaTime()
            var absolute = placement.presentation()?.position.y ?? placement.solve?.y(atOffset: pass.shown) ?? placement.position.y
            if placement.presentation() == nil,
               let residual = placement.animation(forKey: LoomAttachmentLayer.passPositionKey) as? CABasicAnimation,
               let y = (residual.fromValue as? NSValue)?.pointValue.y {
                let elapsed = placement.convertTime(time, from: nil) - residual.beginTime
                absolute += y * CGFloat(1 - LoomResidualCurve.progress(residual, elapsed: elapsed))
            }
            pass.attachments[id] = LoomAttachmentPassSample(layer: placement, screenY: absolute - pass.shown,
                                                           opacity: LoomKeyedRowGhost.sampleOpacity(placement, at: time, key: LoomAttachmentLayer.passOpacityKey),
                                                           solve: placement.solve)
        }
    }

    func animateAnchoredAttachments(_ pass: LoomAnchoredPass, previousIDs: Set<Value>) {
        guard pass.fullReplace == nil, pass.viewport != nil,
              let layer = pass.scroll.renderObject as? ScrollLayer,
              !layer.attachments.isEmpty || !pass.attachmentDepartures.isEmpty else { return }
        CATransaction.begin()
        defer { CATransaction.commit() }
        var installedPassTracks = false
        CATransaction.setCompletionBlock { [weak renderer] in
            if installedPassTracks, let renderer { renderer.activeAttachmentPassTracks -= 1 }
        }
        let origin = pass.hasViewportTrack ? pass.origin ?? pass.shown : pass.scroll.scrollOffset.y
        for (id, placement) in layer.attachments {
            if let before = pass.attachments[id], let solve = placement.solve, before.solve != solve || pass.hasViewportTrack {
                let shift = before.screenY + origin - solve.y(atOffset: origin)
                if abs(shift) > 0.01 {
                    if pass.animate(placement, key: LoomAttachmentLayer.passPositionKey, path: "position", from: shift, to: 0) {
                        installedPassTracks = true
                    }
                } else {
                    placement.removeAnimation(forKey: LoomAttachmentLayer.passPositionKey)
                }
            } else if pass.attachments[id] == nil, !previousIDs.contains(id), placement.opacity > 0 {
                if pass.animate(placement, key: LoomAttachmentLayer.passOpacityKey, path: "opacity", from: 0, to: CGFloat(placement.opacity)) {
                    installedPassTracks = true
                }
            }
            for member in placement.members.values {
                if let backing = member.control?.view.backingLayer { placement.copyPassTracks(to: backing) }
            }
        }
        if installedPassTracks { renderer.activeAttachmentPassTracks += 1 }
        for (ghost, opacity) in pass.attachmentDepartures {
            ghost.fade(using: { pass.animate($0, key: "retire", path: "opacity", from: CGFloat(opacity), to: 0) }) {}
        }
        pass.attachmentDepartures.removeAll()
    }

    func parkDepartingAttachments(_ pass: LoomAnchoredPass) {
        guard pass.viewport != nil, pass.fullReplace == nil, let layer = pass.oldLayer,
              !pass.attachments.isEmpty else { return }
        let curve = pass.transitionCurve ?? .init(kind: .timing("easeOut"), duration: pass.motion?.duration ?? 0, delay: 0)
        var destination: Set<Value> = []
        for list in lazyLists(in: pass.scroll) {
            guard list.attachmentRows != nil, let (_, top) = verticalListTop(list) else { continue }
            let window = attachmentRenderWindow(pass.scroll, layer: layer, top: top)
            destination.formUnion(attachmentBands(in: list, intersecting: window).map { $0.spec.id })
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let clock = CACurrentMediaTime()
        for (id, before) in pass.attachments where !destination.contains(id) {
            let placement = before.layer
            guard let element = placement.element, let overlay = layer.attachmentOverlay else { continue }
            let ghost = LoomKeyedRowGhost(content: layer.content, curve: curve, at: clock)
            ghost.mount()
            let document = mediaContainers[ObjectIdentifier(pass.scroll)]?.document
            let nativeOpacity: Float? = placement.drivesVisibility || placement.animation(forKey: LoomAttachmentLayer.passOpacityKey) != nil ? 1 : nil
            for member in placement.members.values {
                if let element = member.element, let control = member.control, !(control is LoomHostFramedControl),
                   ghost.adopt(control, in: document, opacity: nativeOpacity) { releaseKeyedRowNative(element) }
            }
            renderer.parkScrollWindowRows([element], source: placement, in: placement)
            placement.position.y = before.screenY + (pass.origin ?? pass.scroll.scrollOffset.y)
            placement.opacity = 1
            placement.removeAllAnimations()
            overlay.addSublayer(placement)
            ghost.adopt(placement, keepsRevealGeometry: true, samplePresentation: false)
            layer.attachments[id] = nil
            pass.attachmentDepartures.append((ghost, before.opacity))
        }
    }
}

extension LoomAttachmentLayer {
    static let passPositionKey = "loom.attach.pass.position"
    static let passOpacityKey = "loom.attach.pass.opacity"

    func copyPassTracks(to layer: CALayer) {
        for key in [Self.passPositionKey, Self.passOpacityKey] {
            guard let animation = animation(forKey: key)?.copy() as? CAAnimation else {
                layer.removeAnimation(forKey: key)
                continue
            }
            animation.beginTime = layer.convertTime(animation.beginTime, from: self)
            layer.add(animation, forKey: key)
        }
    }
}
