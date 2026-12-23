import Foundation

public enum EditorToolViewsPolicy {
    public static let rowPillInsetX: CGFloat = 8
    public static let rowPillInsetY: CGFloat = 1.5
    public static let rowPillMinimumDimension: CGFloat = 4
    public static let rowPillCornerRadius: CGFloat = 10

    public struct ItemSecondaryVisibility: Equatable, Sendable {
        public let isSubtitleHidden: Bool
        public let isInlineDetailHidden: Bool

        public init(isSubtitleHidden: Bool, isInlineDetailHidden: Bool) {
            self.isSubtitleHidden = isSubtitleHidden
            self.isInlineDetailHidden = isInlineDetailHidden
        }
    }

    public struct SectionHeaderPresentation: Equatable, Sendable {
        public let topOffset: CGFloat
        public let title: String
        public let countText: String
        public let chevronSymbol: String

        public init(topOffset: CGFloat, title: String, countText: String, chevronSymbol: String) {
            self.topOffset = topOffset
            self.title = title
            self.countText = countText
            self.chevronSymbol = chevronSymbol
        }
    }

    public static func rowSelectionPill(bounds: CGRect, selected: Bool, hovered: Bool) -> CGRect? {
        guard selected || hovered else { return nil }
        let pill = bounds.insetBy(dx: rowPillInsetX, dy: rowPillInsetY)
        guard pill.width > rowPillMinimumDimension, pill.height > rowPillMinimumDimension else {
            return nil
        }
        return pill
    }

    public static func itemSecondaryVisibility(subtitle: String, selected: Bool, hovered: Bool) -> ItemSecondaryVisibility {
        let hasSubtitle = !subtitle.isEmpty
        return ItemSecondaryVisibility(
            isSubtitleHidden: !(selected && hasSubtitle),
            isInlineDetailHidden: !(!selected && hovered && hasSubtitle)
        )
    }

    public static func sectionHeader(title: String, count: Int, collapsed: Bool, isFirst: Bool) -> SectionHeaderPresentation {
        SectionHeaderPresentation(
            topOffset: isFirst ? 1 : 4,
            title: title.uppercased(),
            countText: "\(count)",
            chevronSymbol: collapsed ? "chevron.right" : "chevron.down"
        )
    }
}
