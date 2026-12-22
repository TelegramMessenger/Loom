import Foundation
import LoomCore

enum LoomThemeRead {
    static func key(_ theme: LoomTheme) -> Value { .int(theme.identity) }

    static func backingScale(_ scale: CGFloat) -> Value { .double(Double(scale)) }

    static func colorComponents(_ color: Value, theme: LoomTheme) -> Value {
        if case let .list(items) = color {
            guard items.count <= 64 else { return .null }
            return .list(items.map { components($0, theme: theme) })
        }
        return components(color, theme: theme)
    }

    static func components(_ color: Value, theme: LoomTheme) -> Value {
        guard let ref = ColorRef(color), let resolved = theme.colorOrNil(ref),
              let srgb = LoomTheme.srgbComponents(resolved) else { return .null }
        return .list([.double(srgb[0]), .double(srgb[1]), .double(srgb[2]), .double(srgb[3])])
    }
}

final class LoomThemeListeners {
    private var listeners: [Int: () -> Void] = [:]
    private var next = 0

    func observe(_ changed: @escaping () -> Void) -> () -> Void {
        let id = next
        next += 1
        listeners[id] = changed
        return { [weak self] in self?.listeners[id] = nil }
    }

    func notify() {
        for id in listeners.keys.sorted() { listeners[id]?() }
    }

    var count: Int { listeners.count }
}
