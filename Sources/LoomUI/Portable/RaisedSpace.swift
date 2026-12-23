import LoomCore

enum LoomRaisedSpace {
    case root
    case scroll(Element)

    init?(of e: Element, raisesInLists: Bool) {
        var scroll: Element?
        var inList = false
        var horizontal = false
        var p = e.parent
        while let x = p {
            if x.kind == .list {
                guard !inList, scroll == nil, raisesInLists else { return nil }
                inList = true
            } else if e.style.aboveNativesInScroll, x.kind == .hlist || (x.kind == .hscroll && !x.style.pager) {
                guard scroll == nil, !inList else { return nil }
                horizontal = true
            } else if x.kind.isScroll || x.kind == .hlist {
                guard scroll == nil, !horizontal, x.kind == .scroll else { return nil }
                scroll = x
            }
            p = x.parent
        }
        if let scroll {
            self = .scroll(scroll)
        } else {
            guard !inList else { return nil }
            self = .root
        }
    }

    static func overMedia(_ e: Element, scrollsDown: (Element) -> Bool) -> Element? {
        var p = e.parent
        var found: Element?
        while let x = p {
            if found == nil {
                if x.kind == .hscroll || x.kind == .hlist { return nil }
                if x.kind == .scroll {
                    guard scrollsDown(x), !x.style.aboveNatives else { return nil }
                    found = x
                }
            } else if x.style.aboveNatives {
                return nil
            }
            p = x.parent
        }
        return found
    }
}
