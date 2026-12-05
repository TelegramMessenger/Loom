import AppKit
import CoreText

typealias LoomNativeFont = NSFont

struct LoomTextFont {
    let native: LoomNativeFont

    init(_ native: LoomNativeFont) {
        self.native = native
    }

    var ascent: CGFloat { CTFontGetAscent(native) }
    var descent: CGFloat { CTFontGetDescent(native) }
    var leading: CGFloat { CTFontGetLeading(native) }
    var capHeight: CGFloat { CTFontGetCapHeight(native) }
    var lineHeight: CGFloat { floor(ascent + descent) }
    var spacing: CGFloat { floor(lineHeight * 0.12) }
}
