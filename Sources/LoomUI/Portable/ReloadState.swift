import Foundation
import LoomCore

@_spi(LoomDesktop) public struct LoomReloadState {
    public let slots: [String: Value]
    let row: LoomHeldRow?
    private let first: CGFloat?
    private var scrolls: [(id: String, kind: NodeKind, offset: CGFloat)] = []

    public init(_ runtime: LoomRuntime) {
        slots = Self.slots(of: runtime)
        let list = runtime.root.scroll { $0.kind == .scroll }
        row = list.flatMap { LoomHeldRow(firstShownIn: $0, of: runtime) }
        first = list?.scrollPosition
        runtime.root.forEachDescendant { e in
            guard e.kind.isScroll, e !== list, !e.isPager, !e.style.id.isEmpty, !e.isInactiveAlternative else { return }
            let offset = e.leadingScrollOffset(e.scrollPosition)
            if offset != 0 { scrolls.append((e.style.id, e.kind, offset)) }
        }
    }

    static func slots(of runtime: LoomRuntime) -> [String: Value] {
        let secrets = runtime.secretSlotNames
        var slots: [String: Value] = [:]
        for slot in runtime.document.state where !secrets.contains(slot.name) {
            if let value = runtime.value(of: slot.name) { slots[slot.name] = value }
        }
        return slots
    }

    public func rowOffset(in runtime: LoomRuntime) -> (scroll: Element, offset: CGFloat)? {
        guard let scroll = runtime.root.scroll(where: { $0.kind == .scroll }), let target = row?.place(in: scroll, of: runtime)?.target else { return nil }
        return (scroll, target)
    }

    public func restoreScrolls(in runtime: LoomRuntime, _ place: (_ scroll: Element, _ offset: CGFloat) -> Void) {
        if row == nil, let first, let scroll = runtime.root.scroll(where: { $0.kind == .scroll }) { place(scroll, first) }
        for (id, kind, offset) in scrolls {
            if let scroll = runtime.root.scroll(where: { $0.kind == kind && $0.style.id == id }) { place(scroll, scroll.leadingScrollOffset(offset)) }
        }
    }
}

extension LoomReloadState {
    func hold(in view: LoomView, updateImmediately: Bool) {
        if let row { view.setScrollPosition(LoomView.LoomScrollPosition(key: row.key, offset: row.offset), updateImmediately: updateImmediately) }
    }

    func restore(in view: LoomView) {
        if row != nil { view.setScrollPosition(nil) }
        restoreScrolls(in: view.runtime) { scroll, offset in
            let distance = offset - scroll.scrollPosition
            if scroll.kind == .scroll { view.scroll(scroll, by: distance) } else { view.scroll(scroll, byX: distance) }
        }
    }
}

private extension Element {
    func scroll(where matches: (Element) -> Bool) -> Element? {
        if matches(self) { return self }
        for child in children where hostsChosenAlternative(child) {
            if let found = child.scroll(where: matches) { return found }
        }
        return nil
    }
}
