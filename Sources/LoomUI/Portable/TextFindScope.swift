import Foundation
import LoomCore

struct LoomTextFindScope {
    let width: CGFloat
    private let state: [Value]
    private let stateNames: [String]
    private let rowCount: Int
    private let displayOrder: [Int]?

    init(of list: Element, in runtime: LoomRuntime) {
        stateNames = runtime.textProjectionSlots(for: list).map { runtime.document.state[$0].name }
        state = stateNames.map { runtime.value(of: $0) ?? .null }
        width = list.layoutParent!.frame.width - list.layoutParent!.style.padding.horizontal
        rowCount = list.rowCount
        displayOrder = list.displayOrder
    }

    func holds(for list: Element, in runtime: LoomRuntime) -> Bool {
        guard !list.isInactiveAlternative, list.rowCount == rowCount, list.displayOrder == displayOrder, let parent = list.layoutParent,
              parent.frame.width - parent.style.padding.horizontal == width,
              stateNames.map({ runtime.value(of: $0) ?? .null }) == state else { return false }
        return Self.isShown(list, in: runtime.root) { _ in true }
    }

    static func canSearch(_ list: Element, in runtime: LoomRuntime) -> Bool {
        guard list.isLazy, !list.isInactiveAlternative, list.layoutParent?.kind == .list, !list.isLazyGrid,
              !runtime.hasLazyRowResources else { return false }
        return isShown(list, in: runtime.root) { element in
            let style = element.style
            return !style.hasNonShapeEffects && (!style.clip || element.kind.isScroll)
                && style.scale == 1 && style.scaleX == 1 && style.scaleY == 1 && style.rotation == 0
        }
    }

    private static func isShown(_ list: Element, in root: Element, where allowed: (Element) -> Bool) -> Bool {
        var ancestor: Element? = list
        while let element = ancestor {
            guard !element.style.hidden, element.style.opacity > 0, !element.isPager, allowed(element) else { return false }
            if element === root { return true }
            ancestor = element.parent
        }
        return false
    }
}
