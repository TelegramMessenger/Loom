import Foundation

public extension FontSpec {
    func applying(_ run: LoomRun, pointSize: (FontSpec) -> CGFloat) -> FontSpec {
        var font = self
        if let weight = run.weight { font.weight = weight }
        if run.mono { font.monospaced = true; font.digits = nil; font.familyIndex = 0 }
        if let size = run.size {
            font.size = CGFloat(size)
        } else if run.code {
            font.size = max(1, pointSize(font) - 1)
        }
        return font
    }
}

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
