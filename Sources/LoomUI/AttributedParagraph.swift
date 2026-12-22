import Foundation
import LoomCore

extension TextSystem {
    public typealias AttributedParagraphOptions = LoomParagraphOptions
    public typealias AttributedParagraphBlock = LoomParagraphBlock
    public typealias AttributedParagraphShape = LoomParagraphShape

    public struct AttributedParagraph {
        public let label: LoomCoreTextBackend.Label
        private let paragraph: LoomParagraph

        public init(_ source: LoomCoreTextBackend.Label, blocks: [AttributedParagraphBlock] = [], embeddedRanges: [NSRange] = [],
                    underlineRanges: [NSRange] = [], undecoratedRanges: [NSRange] = []) {
            label = source.hidingGlyphs(in: embeddedRanges)
            let (hasStrikethrough, hasUnderline) = label.decorationFlags
            paragraph = LoomParagraph(label, shaped: hasStrikethrough ? label.removingStrikethrough() : label, blocks: blocks,
                                      embeddedRanges: embeddedRanges, underlineRanges: underlineRanges, undecoratedRanges: undecoratedRanges,
                                      hasDecorations: hasStrikethrough || !embeddedRanges.isEmpty || !underlineRanges.isEmpty || hasUnderline)
        }

        init(unmodified label: LoomCoreTextBackend.Label, blocks: [AttributedParagraphBlock]) {
            self.label = label
            paragraph = LoomParagraph(label, shaped: label, blocks: blocks)
        }

        public func shape(width: CGFloat, options: AttributedParagraphOptions = .init()) -> AttributedParagraphShape {
            paragraph.shape(width: width, options: options)
        }
    }

    public static func shapeAttributedParagraph(_ text: LoomCoreTextBackend.Label, width: CGFloat, lineLimit: Int? = nil,
                                                truncationReserve: CGFloat = 0, blocks: [AttributedParagraphBlock] = [],
                                                defaultFont: LoomFont? = nil) -> AttributedParagraphShape {
        shapeAttributedParagraph(text, width: width, lineLimit: lineLimit, truncationReserve: truncationReserve,
                                 blocks: blocks, defaultFont: defaultFont, topLeadingCutout: nil)
    }

    public static func shapeAttributedParagraph(_ text: LoomCoreTextBackend.Label, width: CGFloat, lineLimit: Int? = nil,
                                                truncationReserve: CGFloat = 0, blocks: [AttributedParagraphBlock] = [],
                                                defaultFont: LoomFont? = nil, topLeadingCutout: CGSize?) -> AttributedParagraphShape {
        var options = AttributedParagraphOptions()
        options.lineLimit = lineLimit
        options.defaultFont = defaultFont
        options.cutouts = .init(topLeading: topLeadingCutout, bottomTrailing: CGSize(width: truncationReserve, height: 0))
        return AttributedParagraph(unmodified: text, blocks: blocks).shape(width: width, options: options)
    }
}
