#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

struct LoomGlyphAtlas {
    struct Glyph {
        let location: Int
        let line: Int
        let ink: CGPoint
        let frame: CGRect
        let cell: CGRect
        let style: Int
    }

    enum BuildResult {
        case atlas(LoomGlyphAtlas)
        case empty
        case failed
    }

    let image: LoomCGImage
    let glyphs: [Glyph]
    let at: CGPoint

    static func supports(_ box: TextBox) -> Bool { false }

    static func make(box: TextBox, color: LoomCGColor, bounds: CGRect, scale: CGFloat, inset: Insets, align: Align, space: LoomCGColorSpace, limit: Int, range: NSRange? = nil) -> LoomGlyphAtlas? { nil }

    static func makeResult(box: TextBox, color: LoomCGColor, bounds: CGRect, scale: CGFloat, inset: Insets, align: Align, space: LoomCGColorSpace, limit: Int, range: NSRange? = nil) -> BuildResult { .failed }
}
#endif
