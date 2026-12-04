import LoomPlatform
import LoomCore

public enum LoomScrollWindowDirection {
    case forward
    case backward
}

final class LoomOutgoingScrollWindow {
    let graphics = CALayer()
    let nativeHost = LoomPresentationHost(frame: .zero)
    let bounds: ClosedRange<CGFloat>
    var controls: [LoomNativeControl] = []

    init(bounds: ClosedRange<CGFloat>) {
        self.bounds = bounds
        graphics.anchorPoint = .zero
        nativeHost.hideScrollWindowFromAccessibility()
    }

    func shift(by offset: CGFloat) {
        graphics.position.y = offset
        nativeHost.frame.origin.y = offset
    }

    func remove() {
        graphics.removeFromSuperlayer()
        for control in controls where control.view.superview === nativeHost {
            control.view.removeFromSuperview()
        }
        nativeHost.removeFromSuperview()
        controls.removeAll()
    }
}

extension LoomView {
    public func replaceScrollWindow(in scroll: Element, list: Element, toOffset offset: CGFloat,
                                    direction: LoomScrollWindowDirection, positionAnimation: (CGFloat) -> CAAnimation,
                                    update: () -> Void, completion: ((Bool) -> Void)? = nil) {
        guard scroll.kind == .scroll, scroll.rendered, offset.isFinite,
              let layer = scroll.renderObject as? ScrollLayer, let oldLayout = verticalListTop(list),
              oldLayout.scroll === scroll else {
            update()
            updateNow()
            self.scroll(scroll, toOffset: offset, positionAnimation: positionAnimation, completion: completion)
            return
        }
        let mounted = mountedScrollWindowRows(in: list)
        guard let first = mounted.first?.0, let last = mounted.last?.0,
              let outgoingBounds = scrollWindowBounds(in: list, top: oldLayout.top, first: first, last: last) else {
            update()
            updateNow()
            self.scroll(scroll, toOffset: offset, positionAnimation: positionAnimation, completion: completion)
            return
        }

        let shown = programmaticScrollOrigin(scroll, layer)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        closeReveal(animated: false)
        prepareProgrammaticScroll(scroll, layer)
        let outgoing = LoomOutgoingScrollWindow(bounds: outgoingBounds)
        outgoing.graphics.bounds.size = layer.content.bounds.size
        outgoing.nativeHost.frame.size = layer.content.bounds.size
        layer.content.addSublayer(outgoing.graphics)
        let elements = mounted.map(\.1)
        parkScrollWindowControls(elements, for: scroll, layer: layer, in: outgoing)
        renderer.parkScrollWindowRows(elements, source: layer.content, in: outgoing.graphics)
        update()
        self.update(force: false, animation: 0, scrollWindowDestination: (scroll, offset))

        guard scroll.renderObject as? ScrollLayer === layer, let incoming = verticalListTop(list),
              incoming.scroll === scroll, list.rowCount > 0 else {
            outgoing.remove()
            self.scroll(scroll, toOffset: offset, positionAnimation: positionAnimation, completion: completion)
            return
        }
        commitProgrammaticDestination(offset, for: scroll)
        let incomingRows = mountedScrollWindowRows(in: list)
        guard let final = verticalListTop(list), final.scroll === scroll,
              let first = incomingRows.first?.0, let last = incomingRows.last?.0,
              let incomingBounds = scrollWindowBounds(in: list, top: final.top, first: first, last: last) else {
            outgoing.remove()
            playProgrammaticScroll(scroll, on: layer, from: shown, positionAnimation: positionAnimation, completion: completion)
            return
        }
        let displacement: CGFloat
        switch direction {
        case .forward: displacement = incomingBounds.lowerBound - outgoing.bounds.upperBound
        case .backward: displacement = incomingBounds.upperBound - outgoing.bounds.lowerBound
        }
        outgoing.shift(by: displacement)
        layer.scrollWindowList = list
        playProgrammaticScroll(scroll, on: layer, from: shown + displacement, positionAnimation: positionAnimation,
                               cleanup: { [weak self, weak layer] in
            layer?.scrollWindowList = nil
            outgoing.remove()
            self?.resumeScrollWindowPrefetch()
        }, completion: completion)
    }

    private func mountedScrollWindowRows(in list: Element) -> [(Int, Element)] {
        guard let rows = list.lazyRows else { return [] }
        return list.renderedRange.compactMap { index in
            guard rows.indices.contains(index), let row = rows[index],
                  row.rendered || row.children.contains(where: hasRowProjection) else { return nil }
            return (index, row)
        }
    }

    private func scrollWindowBounds(in list: Element, top: CGFloat, first: Int, last: Int) -> ClosedRange<CGFloat>? {
        guard list.rowOffsets.indices.contains(first), list.rowOffsets.indices.contains(last),
              list.rowHeightList.indices.contains(last) else { return nil }
        let leading = top + list.rowOffsets[first]
        let trailing = top + list.rowOffsets[last] + list.rowHeightList[last]
        guard leading.isFinite, trailing.isFinite, trailing > leading else { return nil }
        return leading...trailing
    }
}
