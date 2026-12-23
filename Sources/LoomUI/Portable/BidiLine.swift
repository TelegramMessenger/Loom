import Foundation

struct LoomBidiLine {
    let range: NSRange
    let full: NSRange
    let rightToLeftBase: Bool
    let rightToLeftRuns: [NSRange]
    let caret: (Int) -> CGFloat

    static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return true
        default: return false
        }
    }

    func holdsCaret(at index: Int) -> Bool {
        index >= range.location && index <= NSMaxRange(range)
    }

    func index(at x: CGFloat, from minX: CGFloat, to maxX: CGFloat, text: NSString, frame: (NSRange) -> CGRect?) -> Int? {
        if x >= maxX { return rightToLeftBase ? range.location : NSMaxRange(range) }
        if x < minX { return rightToLeftBase ? NSMaxRange(range) : range.location }
        var nearest: (distance: CGFloat, index: Int)?
        var location = range.location
        while location < NSMaxRange(range) {
            let composed = text.rangeOfComposedCharacterSequence(at: location)
            location = NSMaxRange(composed)
            guard let rect = frame(composed) else { continue }
            let rightToLeft = rightToLeftRuns.contains { NSLocationInRange(composed.location, $0) }
            let leftEdge = rightToLeft ? NSMaxRange(composed) : composed.location
            let rightEdge = rightToLeft ? composed.location : NSMaxRange(composed)
            if x >= rect.minX, x < rect.maxX { return x < rect.midX ? leftEdge : rightEdge }
            for (edge, index) in [(rect.minX, leftEdge), (rect.maxX, rightEdge)] where nearest.map({ abs(x - edge) < $0.distance }) ?? true {
                nearest = (abs(x - edge), index)
            }
        }
        return nearest?.index
    }

    func target(from head: Int, right: Bool, text: NSString) -> (index: Int, upstream: Bool) {
        if let index = neighbor(of: head, right: right, text: text) { return (index, false) }
        if right != rightToLeftBase { return (min(NSMaxRange(full), text.length), false) }
        guard full.location > 0 else { return (0, false) }
        if text.character(at: full.location - 1) == 10 { return (full.location - 1, false) }
        return (full.location, true)
    }

    func neighbor(of head: Int, right: Bool, text: NSString) -> Int? {
        let current = caret(head)
        var best: (index: Int, x: CGFloat)?
        var boundary = range.location
        while true {
            if boundary != head {
                let x = caret(boundary)
                let beyond = right ? x > current + 0.5 : x < current - 0.5
                if beyond, best.map({ right ? x < $0.x : x > $0.x }) ?? true { best = (boundary, x) }
            }
            if boundary >= NSMaxRange(range) { break }
            boundary = NSMaxRange(text.rangeOfComposedCharacterSequence(at: boundary))
        }
        return best?.index
    }
}
