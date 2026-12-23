import Foundation
import LoomCore

struct LoomMenuSizing {
    let scrolls: Bool
    let size: CGSize

    init(natural: CGSize, minWidth: CGFloat, maxHeight: CGFloat, screenHeight: CGFloat, entries: [LoomMenuEntry]) {
        let limit = entries.reduce(min(maxHeight, screenHeight - 200)) { limit, entry in
            guard let cap = entry.menuHeightLimit, cap > 0 else { return limit }
            return min(limit, cap)
        }
        scrolls = natural.height > limit
        size = CGSize(width: max(minWidth, natural.width), height: min(natural.height, limit))
    }
}

enum LoomMenuSubtree {
    static func replaceSubmenu(_ list: inout [LoomMenuEntry], source: AnyObject, with entries: [LoomMenuEntry]) -> Bool {
        var found = false
        for index in list.indices {
            if list[index].source === source {
                list[index].submenu = entries
                found = true
            } else if !list[index].submenu.isEmpty, replaceSubmenu(&list[index].submenu, source: source, with: entries) {
                found = true
            }
        }
        return found
    }

    struct Update {
        var dismissFrom: Int?
        var gainedSelected: Int?
        var gainedHovered: Int?
        var clearSelection = false
        var clearHover = false
    }

    static func update(entries: [LoomMenuEntry], previous: [LoomMenuEntry], index: Int, childRow: Int?, selected: Int?, hovered: Int?) -> Update {
        if entries.isEmpty, index > 0 { return Update(dismissFrom: index) }
        var plan = Update()
        if let row = childRow, row >= entries.count || !entries[row].opensSubmenu(titled: previous[row].title, from: previous[row].source) {
            plan.dismissFrom = index + 1
        }
        func gained(_ row: Int?) -> Int? {
            guard let row, row < entries.count, entries[row].hasSubmenu, entries[row].enabled else { return nil }
            return row < previous.count && previous[row].hasSubmenu ? nil : row
        }
        plan.gainedSelected = gained(selected)
        plan.gainedHovered = gained(hovered)
        if let selected { plan.clearSelection = selected >= entries.count || !entries[selected].selectable }
        if let hovered { plan.clearHover = hovered >= entries.count }
        return plan
    }

    static func path(levels: some BidirectionalCollection<Int?>, row: Int) -> [Int] {
        var path = [row]
        for parent in levels.reversed() {
            guard let parent else { break }
            path.append(parent)
        }
        return path.reversed()
    }

    enum Arm { case cancel, schedule(Int) }

    static func arm(_ row: Int?, current: Int?, entries: [LoomMenuEntry], handlesHover: Bool) -> Arm? {
        guard current != row else { return nil }
        guard let row, handlesHover, entries.indices.contains(row), entries[row].hovers, entries[row].selectable, entries[row].enabled else { return .cancel }
        return .schedule(row)
    }

    static func dismiss(from index: Int, count: Int, parentSelection: @autoclosure () -> Int?, parentRow: @autoclosure () -> Int?) -> Bool? {
        guard index > 0, index < count else { return nil }
        guard let row = parentRow() else { return false }
        return parentSelection() == row
    }

    static func pointerRows(rects: (Int) -> CGRect?, entries: [LoomMenuEntry], at point: CGPoint, includingHighlight: Bool) -> (hovered: Int?, highlighted: Int?) {
        var hovered: Int?
        var highlighted: Int?
        for index in entries.indices where entries[index].selectable {
            guard let rect = rects(index) else { continue }
            if hovered == nil, rect.contains(point) { hovered = index }
            if includingHighlight, highlighted == nil, rect.insetBy(dx: 5, dy: 1).contains(point) {
                highlighted = index
            }
            if hovered != nil, !includingHighlight || highlighted != nil { break }
        }
        return (hovered, highlighted)
    }

    struct PointerMove: Equatable {
        var highlighted: Int?
        var clearsSelection = false
        var leavesSubmenu = false
        var opening: Int?
    }

    static func pointerMove(over rows: (hovered: Int?, highlighted: Int?), entries: [LoomMenuEntry], selected: Int?, childRow: Int?) -> PointerMove {
        var move = PointerMove(highlighted: rows.highlighted.flatMap { entries[$0].enabled ? $0 : nil }, leavesSubmenu: childRow != nil && childRow != rows.hovered)
        guard let hovered = rows.hovered, hovered != childRow else { return move }
        move.clearsSelection = selected != nil
        if entries[hovered].hasSubmenu, entries[hovered].enabled { move.opening = hovered }
        return move
    }
}
