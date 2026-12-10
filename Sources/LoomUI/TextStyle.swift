#if canImport(CoreText)
import LoomPlatform
#if canImport(AppKit)
import AppKit
#endif
#if canImport(CoreText)
import CoreText
#endif

enum LoomTextInk: Equatable {
    case none
    case context
    case color(LoomCGColor)
}

struct LoomTextStyle: Equatable {
    var font: LoomFont
    var ink: LoomTextInk

    init(font: LoomFont, ink: LoomTextInk = .none) {
        self.font = font
        self.ink = ink
    }

    var attributes: [NSAttributedString.Key: Any] {
        switch ink {
        case .none:
            return [.font: font]
        case .context:
            return [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
        case let .color(color):
            return [.font: font, .foregroundColor: LoomColor(cgColor: color) ?? LoomColor.labelColor]
        }
    }
}

struct LoomTextRun: Equatable {
    var text: String
    var style: LoomTextStyle
}

extension LoomTextLine {
    init(_ text: String, style: LoomTextStyle) {
        self.init(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style.attributes)))
    }

    init(runs: [LoomTextRun]) {
        let string = NSMutableAttributedString()
        for run in runs { string.append(NSAttributedString(string: run.text, attributes: run.style.attributes)) }
        self.init(CTLineCreateWithAttributedString(string))
    }

    func truncated(to width: CGFloat, token style: LoomTextStyle) -> LoomTextLine {
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: style.attributes))
        return LoomTextLine(CTLineCreateTruncatedLine(ct, Double(width), .end, token) ?? token)
    }
}
#endif
