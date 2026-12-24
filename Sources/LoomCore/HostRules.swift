import Foundation

public struct LoomHostRules {
    public var rowPadding: CGFloat = 0.25
    public var rowKeep: CGFloat?
    public var rigidRows = false
    public var fadesOffscreenMoves = false
    public var moveBackdrop: String?
    public var fractionalFrameIDs: Set<String> = []

    public init() {}

    var followsListMoves: Bool { fadesOffscreenMoves || moveBackdrop != nil }
}

public struct LoomListFade {
    public let host: Element
    public let row: Element?
    public let departs: CGRect?
    public let arrives: Element?
}

struct LoomNotedListMoves {
    struct Noted {
        let move: LoomListMove
        let scroll: Element
        let frame: CGRect?
    }

    private struct Key: Hashable {
        let list: ObjectIdentifier
        let row: Value
    }

    private(set) var noted: [Noted] = []
    private var known: Set<Key> = []

    mutating func note(_ moves: [LoomLazyRowMove]) -> [Element] {
        var shown: [Element] = []
        for move in moves where known.insert(Key(list: ObjectIdentifier(move.list), row: move.key)).inserted {
            guard let (scroll, top) = move.list.verticalListPlace else { continue }
            let made = LoomListMove(move, in: scroll, top: top)
            noted.append(Noted(move: made, scroll: scroll, frame: move.row?.frame))
            if let row = move.row, made.oldY < scroll.frame.height, made.oldY + made.oldHeight > 0 { shown.append(row) }
        }
        return shown
    }

    func fades(in runtime: LoomRuntime) -> [LoomListFade] {
        noted.compactMap { entry in
            let rows = entry.move.list
            guard let host = rows.layoutParent, let (scroll, top) = rows.verticalListPlace, scroll === entry.scroll,
                  let index = runtime.lazyIndex(of: entry.move.key, in: rows, hint: entry.move.oldRow?.locals.last?.asInt),
                  let travel = entry.move.travel(to: index, in: scroll, top: top), travel.crossfades(whenSeenThroughout: false) else { return nil }
            let shift = scroll.scrollOffset.y - entry.move.oldScrollOffset
            return LoomListFade(host: host, row: entry.move.oldRow, departs: travel.startsOnScreen ? entry.frame?.offsetBy(dx: 0, dy: shift) : nil,
                                arrives: travel.endsOnScreen ? rows.lazyRows?[index] : nil)
        }
    }

    func rows(in runtime: LoomRuntime) -> [Element] {
        noted.compactMap { entry in
            let list = entry.move.list
            return entry.move.oldRow.flatMap { $0.parent === list ? $0 : nil } ?? list.children.first { runtime.rowKey(of: $0) == entry.move.key }
        }
    }
}
