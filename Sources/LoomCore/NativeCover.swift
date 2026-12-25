public struct LoomNativeCover {
    private let isPossible: Bool
    private let isRaised: (Element) -> Bool
    private var isCovered = false

    public init(in document: Document, isRaised: @escaping (Element) -> Bool = { _ in true }) {
        isPossible = document.uses(.aboveNatives)
        self.isRaised = isRaised
    }

    public mutating func hides(_ e: Element) -> Bool {
        guard isPossible else { return false }
        if isCovered { return LoomInputLookup.isInput(e) || e.kind == .colorPicker }
        isCovered = covers(e)
        return false
    }

    private func covers(_ e: Element) -> Bool {
        guard e.paintsItself else { return false }
        var isAbove = false
        for x in sequence(first: e, next: \.parent) {
            if x.style.hitThrough || x.style.opacity <= 0 { return false }
            isAbove = isAbove || x.style.aboveNatives && isRaised(x)
        }
        return isAbove
    }
}

public extension Element {
    var paintsItself: Bool {
        let s = style
        switch kind {
        case .spacer:
            return false
        case .vstack, .hstack, .zstack, .list, .hlist, .grid, .wrap, .fits:
            return s.background != nil || s.borderWidth > 0 || s.shadow > 0 || s.hasEffects || s.onTap != nil || s.onDoubleTap != nil || s.onLongPress != nil
                || s.onPress != nil || s.onDrag != nil || s.onMenu != nil
        default:
            return true
        }
    }
}
