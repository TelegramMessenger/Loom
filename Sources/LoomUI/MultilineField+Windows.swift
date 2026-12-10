#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomMultilineField {
    static func lineHeight(_ font: LoomFont) -> CGFloat {
        ceil(font.ascent + font.descent + font.leading)
    }

    static func configure(_ field: LoomFieldView, multiline: Bool) {
        field.wraps = multiline
    }
}
#endif
