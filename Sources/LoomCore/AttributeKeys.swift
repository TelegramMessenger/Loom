#if !canImport(Darwin)
import Foundation

public extension NSAttributedString.Key {
    static let font = NSAttributedString.Key("NSFont")
    static let foregroundColor = NSAttributedString.Key("NSColor")
    static let backgroundColor = NSAttributedString.Key("NSBackgroundColor")
    static let paragraphStyle = NSAttributedString.Key("NSParagraphStyle")
    static let kern = NSAttributedString.Key("NSKern")
    static let link = NSAttributedString.Key("NSLink")
    static let attachment = NSAttributedString.Key("NSAttachment")
    static let underlineStyle = NSAttributedString.Key("NSUnderline")
    static let strikethroughStyle = NSAttributedString.Key("NSStrikethrough")
    static let baselineOffset = NSAttributedString.Key("NSBaselineOffset")
}
#endif
