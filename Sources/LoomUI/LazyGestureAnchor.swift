import AppKit
import LoomCore

extension LoomView {
    func lazyAnchor(for e: Element) -> LoomLazyAnchor? {
        LoomLazyAnchor.capture(for: e, in: runtime)
    }

    func resolveLazyAnchor(_ anchor: LoomLazyAnchor, current: Element?) -> Element {
        anchor.resolve(current: current, in: runtime)
    }

    func isAttached(_ e: Element) -> Bool {
        LoomLazyAnchor.isAttached(e, in: runtime)
    }

    func lazyRowKey(above e: Element) -> Value? {
        LoomLazyAnchor.rowKey(above: e, in: runtime)
    }

    func currentDragElement(_ g: inout LoomDragGesture) -> Element? {
        guard let anchor = g.anchor else { return g.element }
        let e = resolveLazyAnchor(anchor, current: g.element)
        g.element = e
        return e
    }

    func currentPressElement() -> Element? {
        guard let anchor = pressAnchor else { return pressElement }
        let e = resolveLazyAnchor(anchor, current: pressElement)
        pressElement = e
        return e
    }
}
