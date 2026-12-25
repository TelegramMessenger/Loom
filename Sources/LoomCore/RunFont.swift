import Foundation

public extension FontSpec {
    /// The font that a run asks for on top of this one: its weight, the monospaced face, its own size, or one point less than the font for code.
    /// Every renderer takes the run's font from here and only makes the face of it. `pointSize` tells how big this font is once the theme has
    /// resolved it; it is asked only for code that has no size of its own. What a run names by `fontName` is a family: see `family`.
    func applying(_ run: LoomRun, pointSize: (FontSpec) -> CGFloat) -> FontSpec {
        var font = self
        if let weight = run.weight { font.weight = weight }
        if run.mono { font.monospaced = true; font.digits = nil }
        if let size = run.size {
            font.size = CGFloat(size)
        } else if run.code {
            font.size = max(1, pointSize(font) - 1)
        }
        return font
    }
}

/// The font families that texts and themes name, as small indices for `FontSpec.familyIndex`. At most 255 different names are kept for the life of
/// the process (a name is at most 128 bytes); a name that finds the table full gets index 0, the font that was chosen without it. Both calls
/// take a lock, but a font that names no family (index 0) never reaches them.
public enum LoomFontFamilies {
    static let shared = Table(limit: 255)

    public static func index(of name: String) -> UInt8 { shared.index(of: name) }
    public static func name(of index: UInt8) -> String? { shared.name(of: index) }

    final class Table: @unchecked Sendable {
        private let limit: Int
        private let lock = NSLock()
        private var names: [String] = [""]
        private var byName: [String: UInt8] = [:]

        init(limit: Int) { self.limit = limit }

        func index(of name: String) -> UInt8 {
            guard !name.isEmpty else { return 0 }
            lock.lock()
            defer { lock.unlock() }
            if let known = byName[name] { return known }
            guard names.count <= limit else { return 0 }
            let made = UInt8(names.count)
            names.append(name)
            byName[name] = made
            return made
        }

        func name(of index: UInt8) -> String? {
            guard index != 0 else { return nil }
            lock.lock()
            defer { lock.unlock() }
            return Int(index) < names.count ? names[Int(index)] : nil
        }
    }
}
