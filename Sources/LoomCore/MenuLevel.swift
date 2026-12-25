public struct LoomMenuLevel {
    public enum Opening: Equatable { case now(Int), afterDelay(Int) }

    public var entries: [LoomMenuEntry]
    public var selected: Int?
    public var hovered: Int?

    public init(_ entries: [LoomMenuEntry]) { self.entries = entries }

    public var lit: Int? { selected ?? hovered }

    public mutating func move(over rows: (hovered: Int?, highlighted: Int?), childRow: Int?) -> (leavesSubmenu: Bool, opening: Int?) {
        let move = LoomMenuSubtree.pointerMove(over: rows, entries: entries, selected: selected, childRow: childRow)
        hovered = move.highlighted
        if move.clearsSelection { selected = nil }
        return (move.leavesSubmenu, move.opening)
    }

    public mutating func update(_ entries: [LoomMenuEntry], former: [Int?], hovered: Int?) -> Opening? {
        let old = self.entries
        func gained(_ row: Int?) -> Int? {
            row.flatMap { entries[$0].enabled && entries[$0].hasSubmenu && former[$0].map { old[$0].hasSubmenu } != true ? $0 : nil }
        }
        self.entries = entries
        self.hovered = hovered
        selected = selected.flatMap { former.firstIndex(of: $0) }.flatMap { entries[$0].selectable ? $0 : nil }
        return gained(selected).map(Opening.now) ?? gained(hovered).map(Opening.afterDelay)
    }
}
