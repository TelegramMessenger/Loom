#if canImport(CoreText)
import LoomPlatform
import CoreText

package struct LoomTextFont {
    package let native: LoomFont

    package init(_ native: LoomFont) {
        self.native = native
    }

    package var ascent: CGFloat { CTFontGetAscent(native) }
    package var descent: CGFloat { CTFontGetDescent(native) }
    package var leading: CGFloat { CTFontGetLeading(native) }
    package var capHeight: CGFloat { CTFontGetCapHeight(native) }
}
#endif
