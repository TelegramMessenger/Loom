import Foundation

final class LoomThemeColorTable<Source: Hashable, Color> {
    private struct Key: Hashable {
        let source: Source
        let alpha: CGFloat
    }

    private let lock = NSLock()
    private var colors: [Key: Color] = [:]

    func color(_ source: Source, alpha: CGFloat, make: () -> Color) -> Color {
        let key = Key(source: source, alpha: alpha)
        lock.lock()
        defer { lock.unlock() }
        if let known = colors[key] { return known }
        if colors.count >= 512 { colors.removeAll(keepingCapacity: true) }
        let color = make()
        colors[key] = color
        return color
    }
}
