import Foundation
import LoomGeometry

package struct LoomScrollPin {
    package static let rowLimit = 160

    package let scroll: Element
    package var offset: CGFloat
    package let edge: Bool
    package let held: Bool
    package let populated: Bool
    package let maxBefore: CGFloat
    package private(set) var rows: [(row: Element, list: Element, y: CGFloat)] = []

    package init(_ scroll: Element, held: Bool) {
        self.scroll = scroll
        self.held = held
        offset = scroll.scrollOffset.y
        edge = !held && (scroll.anchorsBottom ? scroll.sticksToBottom : scroll.scrollOffset.y <= 0.5)
        populated = scroll.contentSize.height - scroll.contentLead > scroll.contentInsetTop + scroll.contentInsetBottom + scroll.style.padding.vertical + 0.5
        maxBefore = scroll.maxScrollOffset
    }

    package var takesRows: Bool { !edge && !held }
    package var staysAtBottom: Bool { edge && scroll.anchorsBottom && populated }
    package var shift: CGFloat { scroll.scrollOffset.y - offset }

    package static func hasPlacedRows(_ list: Element) -> Bool {
        list.rowCount > 0 && list.offsetsLaidOut && list.rowOffsets.count == list.rowCount && list.rowHeightList.count == list.rowCount
    }

    package mutating func pinRows(of list: Element, top: CGFloat, shownOffset: CGFloat, settled: Element?, sticky pinned: Element? = nil, limit: Int) {
        guard let built = list.lazyRows else { return }
        let offsets = list.rowOffsets
        let sticky = pinned ?? list.pinnedRow?.row
        if let settled, settled.parent === list, let index = settled.locals.last?.asInt, index >= 0, index < offsets.count,
           built[index] === settled, settled !== sticky {
            rows = [(settled, list, top + offsets[index])]
            return
        }
        let heights = list.rowHeightList
        let visibleTop = shownOffset - top, visibleBottom = visibleTop + scroll.frame.height
        let low = offsets.prefixEnd { $0 < visibleTop }
        var index = list.gridRowStart(max(0, low - 1))
        while index < offsets.count && offsets[index] < visibleBottom && rows.count < limit {
            let height = heights[index]
            if let row = built[index], row !== sticky, height > 0.5, offsets[index] + height > visibleTop + 0.5,
               !list.isLazyGrid || !list.gridSectionStart(index).header {
                rows.append((row, list, top + offsets[index]))
            }
            index += 1
        }
    }

    package mutating func sortRows() {
        if rows.count > 1 { rows.sort { $0.y < $1.y } }
    }

    package func survivor(excluding moved: Set<ObjectIdentifier>) -> (index: Int, y: CGFloat)? {
        LoomListAnchor.survivor(count: rows.count, inGrid: rows.first?.list.isLazyGrid == true, excluding: moved, row: { rows[$0].row }, at: { place(of: rows[$0]) })
    }

    package func target(keeping index: Int, at y: CGFloat) -> CGFloat {
        let overscrolled = scroll.elasticOffsets && (offset < 0 || offset > maxBefore + 0.5)
        let target = offset + (y - rows[index].y)
        return overscrolled ? target : min(max(0, target), scroll.maxScrollOffset)
    }

    var drift: CGFloat? {
        rows.compactMap { pin in place(of: pin).map { $0 - pin.y } }.min { abs($0) < abs($1) }
    }

    func at(_ offset: CGFloat) -> LoomScrollPin {
        guard offset != self.offset else { return self }
        var pin = LoomScrollPin(scroll, held: held)
        pin.rows = rows
        return pin
    }

    mutating func restore(excluding moved: Set<ObjectIdentifier> = []) -> Bool {
        guard takesRows, let (index, y) = survivor(excluding: moved) else { return false }
        scroll.scrollOffset.y = target(keeping: index, at: y)
        scroll.sticksToBottom = scroll.scrollOffset.y >= scroll.maxScrollOffset - 0.5
        rows = [rows[index]]
        return true
    }

    private func place(of pin: (row: Element, list: Element, y: CGFloat)) -> CGFloat? {
        guard pin.row.parent === pin.list,
              let index = pin.row.locals.last?.asInt, index >= 0, index < pin.list.rowOffsets.count,
              pin.list.lazyRows?[index] === pin.row, let (scroll, top) = pin.list.verticalListPlace, scroll === self.scroll else { return nil }
        return top + pin.list.rowOffsets[index]
    }
}

package struct LoomStripAnchor {
    package let scroll: Element
    package let rows: Element
    package let row: Int
    package let offset: CGFloat
    package let trailing: CGFloat?

    package init?(_ rows: Element) {
        guard let list = rows.layoutParent, rows.rowCount > 0, rows.offsetsValid, rows.rowOffsets.count == rows.rowCount, list.kind == .hlist else { return nil }
        var lead = list.style.logicalPadding.leading
        var node = list
        var found: Element?
        while true {
            lead += node.frame.minX
            guard let parent = node.layoutParent else { break }
            if parent.kind == .hscroll { found = parent; break }
            node = parent
        }
        guard let scroll = found else { return nil }
        var start = scroll.scrollOffset.x - lead
        if list.rightToLeft { start = list.frame.width - 2 * list.style.logicalPadding.leading - start - scroll.frame.width }
        let offsets = rows.rowOffsets
        let low = offsets.prefixEnd { $0 <= start }
        self.scroll = scroll
        self.rows = rows
        row = max(0, low - 1)
        offset = offsets[row]
        trailing = list.rightToLeft ? scroll.contentSize.width - scroll.scrollOffset.x : nil
    }

    package var target: CGFloat? {
        let offsets = rows.rowOffsets
        guard row < offsets.count, offsets[row] != offset else { return nil }
        let shift = offsets[row] - offset
        let x = min(max(0, trailing.map { scroll.contentSize.width - $0 - shift } ?? scroll.scrollOffset.x + shift), max(0, scroll.contentSize.width - scroll.frame.width))
        return x == scroll.scrollOffset.x ? nil : x
    }
}
