import Foundation

extension Element {
    public var pageWidth: CGFloat { max(0, frame.width - storedStyle.padding.horizontal) }

    public var pagerRest: CGFloat { LayoutEngine.pagerRest(self, page: selectedPage, width: pageWidth) }

    public func pagerOffset(showing x: CGFloat) -> CGFloat {
        rightToLeft ? x - pagerRest : pagerRest - x
    }
}
