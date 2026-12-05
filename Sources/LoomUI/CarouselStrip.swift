import LoomCore
import LoomPlatform

struct LoomCarouselRow {
    let key: Value
    let element: Element
    let frame: CGRect
}

struct LoomCarouselSnapshot {
    let rows: [LoomCarouselRow]
    let committedKeys: [[Value]]?
    let margin: CGFloat

    init(view: LoomView, scroll: Element, offset: CGFloat, margin: CGFloat) {
        self.margin = margin.isFinite ? max(0, margin) : 0
        rows = view.carouselRows(in: scroll, offset: offset, margin: self.margin)
        committedKeys = rows.isEmpty ? nil : view.committedCarouselKeys(in: scroll)
    }
}

final class LoomCarouselWindow {
    private var verticalRange: Range<CGFloat>
    private var contentMask: CALayer?
    private var nativeMask: CALayer?

    init(_ verticalRange: Range<CGFloat>) { self.verticalRange = verticalRange }

    private func mask(in layer: CALayer?) -> CALayer? {
        guard let layer, layer.mask == nil else { return nil }
        let mask = CALayer()
        mask.backgroundColor = LoomColor.black.cgColor
        mask.frame = CGRect(x: 0, y: verticalRange.lowerBound, width: layer.bounds.width,
                            height: verticalRange.upperBound - verticalRange.lowerBound)
        layer.mask = mask
        return mask
    }

    func install(on layer: ScrollLayer) {
        contentMask = mask(in: layer.content)
        nativeMask = mask(in: layer.mirror)
    }

    func shift(by offset: CGFloat) {
        verticalRange = (verticalRange.lowerBound + offset)..<(verticalRange.upperBound + offset)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentMask?.position.y += offset
        nativeMask?.position.y += offset
        CATransaction.commit()
    }

    func replaceMirror(_ previous: CALayer?, with mirror: CALayer?) {
        if let nativeMask, previous?.mask === nativeMask { previous?.mask = nil }
        nativeMask = mask(in: mirror)
    }

    func remove(from layer: ScrollLayer) {
        if let contentMask, layer.content.mask === contentMask { layer.content.mask = nil }
        if let nativeMask, layer.mirror?.mask === nativeMask { layer.mirror?.mask = nil }
        contentMask = nil
        nativeMask = nil
    }
}

final class LoomCarouselStrip {
    static let name = "loom.carousel.strip"
    let graphics = CALayer()
    let natives = LoomMediaScrollContainer(frame: .zero)
    let rows: [Element]
    var controls: [LoomNativeControl] = []
    private var capturedY: CGFloat?

    init(scroll: ScrollLayer, rows: [Element]) {
        self.rows = rows
        graphics.name = Self.name
        graphics.anchorPoint = .zero
        graphics.bounds = scroll.bounds
        graphics.actions = LoomSwipeSession.noActions
        scroll.insertSublayer(graphics, below: scroll.content)
        natives.hideCarouselFromAccessibility()
    }

    func remove() {
        graphics.removeFromSuperlayer()
        for control in controls where control.view.superview === natives.document { control.view.removeFromSuperview() }
        natives.removeFromSuperview()
        controls.removeAll()
    }

    func capture(using track: LoomProgrammaticScroll) {
        capturedY = graphics.presentation()?.position.y ?? graphics.position.y + track.correction(on: graphics)
    }

    func install(_ animation: CAPropertyAnimation, at start: CFTimeInterval, correction: CGFloat) {
        let shown = capturedY ?? graphics.position.y
        capturedY = nil
        graphics.position.y = shown - correction
        natives.document.frame.origin.y = graphics.position.y
        for layer in [graphics, natives.document.backingLayer].compactMap({ $0 }) {
            guard let motion = animation.copy() as? CAPropertyAnimation else { continue }
            motion.delegate = nil
            motion.beginTime = layer.convertTime(start, from: nil)
            layer.add(motion, forKey: LoomProgrammaticScroll.key)
        }
    }
}

extension LoomView {
    func carouselRows(in scroll: Element, offset: CGFloat, margin: CGFloat) -> [LoomCarouselRow] {
        lazyLists(in: scroll).flatMap { list -> [LoomCarouselRow] in
            guard let (_, top) = verticalListTop(list) else { return [] }
            return list.children.compactMap { row in
                guard let index = row.locals.last?.asInt, list.rowOffsets.indices.contains(index),
                      list.rowHeightList.indices.contains(index) else { return nil }
                let y = top + list.rowOffsets[index]
                let height = abs(list.rowHeightList[index])
                guard y < offset + scroll.frame.height + margin, y + height > offset - margin else { return nil }
                return LoomCarouselRow(key: row.key, element: row,
                                       frame: CGRect(x: 0, y: y, width: list.frame.width, height: height))
            }
        }.sorted { $0.frame.minY < $1.frame.minY }
    }

    fileprivate func committedCarouselKeys(in scroll: Element) -> [[Value]]? {
        var keys: [[Value]] = []
        for list in lazyLists(in: scroll) {
            guard let committed = runtime.committedLazyRowKeys(of: list) else { return nil }
            keys.append(committed)
        }
        return keys
    }

    func stageCarousel(_ pass: LoomAnchoredPass, layer: ScrollLayer) {
        guard let snapshot = pass.carousel, !snapshot.rows.isEmpty, let policy = pass.motion?.carousel,
              let oldFirst = snapshot.rows.first, pass.origin != nil else { return }
        let scroll = pass.scroll
        let incoming = carouselRows(in: scroll, offset: scroll.scrollOffset.y, margin: snapshot.margin)
        guard let newFirst = incoming.first,
              Set(snapshot.rows.map(\.key)).isDisjoint(with: incoming.map(\.key)) else { return }
        let newTop = newFirst.frame.minY
        let newBottom = incoming.map { $0.frame.maxY }.max() ?? newTop
        guard newBottom > newTop else { return }
        let oldTop = oldFirst.frame.minY - pass.shown
        let oldBottom = (snapshot.rows.map { $0.frame.maxY }.max() ?? oldTop) - pass.shown
        let center = scroll.scrollOffset.y + scroll.frame.height / 2
        let survivors = snapshot.rows.sorted { abs($0.frame.midY - pass.shown - pass.oldViewportHeight / 2) <
            abs($1.frame.midY - pass.shown - pass.oldViewportHeight / 2) }
        let witness = survivors.lazy.compactMap { self.anchoredRow($0.key, in: scroll) }.first
        let entry: LoomCarouselEntry
        if let witness { entry = witness.frame.midY < center ? .fromBottom : .fromTop }
        else { entry = policy.entry }
        let origin = entry == .fromTop ? newBottom - oldTop : newTop - oldBottom
        guard origin.isFinite, abs(origin - scroll.scrollOffset.y) > 0.01 else { return }
        let rows = snapshot.rows.map(\.element)
        let strip = LoomCarouselStrip(scroll: layer, rows: rows)
        var attachments: [(id: Value, layer: LoomAttachmentLayer, element: Element, y: CGFloat, opacity: Float)] = []
        for (id, placement) in layer.attachments {
            guard let element = placement.element, !placement.isHidden, placement.opacity > 0 else { continue }
            let y = (placement.presentation()?.position.y ?? placement.solve?.y(atOffset: pass.shown) ?? placement.position.y) - pass.shown
            if y < pass.oldViewportHeight + snapshot.margin, y + element.frame.height > -snapshot.margin {
                let opacity = LoomKeyedRowGhost.sampleOpacity(placement, at: CACurrentMediaTime(), key: LoomAttachmentLayer.passOpacityKey)
                attachments.append((id, placement, element, y, opacity))
            }
        }
        parkCarouselControls(rows + attachments.map(\.element), scroll: scroll, layer: layer, strip: strip, shown: pass.shown)
        renderer.parkScrollWindowRows(rows, source: layer.content, in: strip.graphics, viewport: layer, shown: pass.shown)
        for attachment in attachments {
            let placement = attachment.layer
            renderer.parkScrollWindowRows([attachment.element], source: placement, in: placement)
            placement.removeAllAnimations()
            placement.position.y = attachment.y
            placement.opacity = attachment.opacity
            placement.zPosition = 1
            strip.graphics.addSublayer(placement)
            layer.attachments[attachment.id] = nil
        }
        pass.strips.append(strip)
        pass.incomingWindow = LoomCarouselWindow(newTop..<newBottom)
        if let committedKeys = snapshot.committedKeys {
            var keys = Set<Value>()
            for committed in committedKeys { keys.formUnion(committed) }
            let inserted = incoming.filter { !keys.contains($0.key) }
            let fullReplace = inserted.count == incoming.count
            pass.fullReplace = fullReplace
            if !fullReplace, policy.fadesEnteringRows { pass.entering = inserted.map(\.element) }
        } else {
            pass.fullReplace = false
        }
        pass.origin = origin
    }
}
