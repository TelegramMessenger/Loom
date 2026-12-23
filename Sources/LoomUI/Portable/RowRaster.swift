import LoomCore

public enum LoomRasterSpace {
    static let group = Value.string("row")
    static let thumb = Value.string("thumb")

    static func inRowGroup(_ e: Element) -> Bool {
        guard e.style.mask == thumb else { return false }
        var p = e.parent
        var depth = 0
        while let x = p, depth < 6 {
            if x.style.mask == group { return true }
            p = x.parent
            depth += 1
        }
        return false
    }

    static func sourceSpace(_ e: Element, window: LoomColorSpace, sRGB: LoomColorSpace, drawsRowThumbInWindowSpace: (String) -> Bool) -> LoomColorSpace? {
        guard window !== sRGB, inRowGroup(e), drawsRowThumbInWindowSpace(e.style.image) else { return nil }
        return window
    }
}
