struct ScreenStack<Screen: AnyObject> {
    private(set) var screens: [Screen]

    init(root: Screen) {
        screens = [root]
    }

    mutating func insert(_ screen: Screen, at index: Int) {
        if let old = screens.firstIndex(where: { $0 === screen }) { screens.remove(at: old) }
        screens.insert(screen, at: max(0, min(index, screens.count)))
    }

    mutating func remove(_ screen: Screen) -> Bool {
        guard let index = screens.firstIndex(where: { $0 === screen }) else { return false }
        screens.remove(at: index)
        return true
    }

    mutating func truncate(to count: Int) -> [Screen] {
        guard (0..<screens.count).contains(count) else { return [] }
        let removed = Array(screens.dropFirst(count))
        screens.removeLast(removed.count)
        return removed
    }

    mutating func pop() -> Screen? {
        guard screens.count > 1 else { return nil }
        return screens.removeLast()
    }

    mutating func replace(with screen: Screen, above root: Screen) -> [Screen] {
        let removed = screens.filter { $0 !== root && $0 !== screen }
        screens = screen === root ? [root] : [root, screen]
        return removed
    }
}
