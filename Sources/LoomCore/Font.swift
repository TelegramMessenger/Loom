import Foundation

enum LoomFontFallback {
    static func monospaced<Face>(
        bold: Bool,
        named: (String) -> Face?,
        fixedPitch: @autoclosure () -> Face?,
        system: @autoclosure () -> Face
    ) -> Face {
        named(bold ? "Menlo-Bold" : "Menlo-Regular") ?? fixedPitch() ?? system()
    }
}

extension LoomFontWeight {
    public init(named name: String) {
        switch name {
        case "ultraLight": self = .ultraLight
        case "thin": self = .thin
        case "light": self = .light
        case "medium": self = .medium
        case "semibold": self = .semibold
        case "bold": self = .bold
        case "heavy": self = .heavy
        case "black": self = .black
        default: self = .regular
        }
    }
}

final class LoomSlantedFaces {
    static let shared = LoomSlantedFaces()
    static let limit = 64

    private let lock = NSLock()
    private var faces: [ObjectIdentifier: (upright: LoomFont, slanted: LoomFont)] = [:]

    func slanted(_ font: LoomFont, make: () -> LoomFont) -> LoomFont {
        let key = ObjectIdentifier(font)
        lock.lock()
        let known = faces[key]?.slanted
        lock.unlock()
        if let known { return known }
        let made = make()
        lock.lock()
        defer { lock.unlock() }
        if faces.count >= Self.limit { faces.removeAll() }
        faces[key] = (font, made)
        return made
    }
}

final class LoomKeptFaces {
    static let monospaced = LoomKeptFaces()
    static let designed = LoomKeptFaces()
    static let limit = 64
    static let attempts = 10

    private let lock = NSLock()
    private var fonts: [String: LoomFont] = [:]

    func resolve(_ make: () -> LoomFont?) -> LoomFont? {
        for attempt in 0..<Self.attempts {
            guard let font = make() else { continue }
            let face = font.fontName
            guard !face.isEmpty else { continue }
            lock.lock()
            defer { lock.unlock() }
            if attempt > 0 || fonts[face] == nil {
                if fonts.count >= Self.limit { fonts.removeAll() }
                fonts[face] = font
            }
            return font
        }
        return nil
    }
}

#if !canImport(AppKit)
extension LoomSymbolAvailability {
    static let system: LoomSymbolCache? = nil
}
#endif
