import Foundation

extension Element {
    public var pageWidth: CGFloat { max(0, frame.width - storedStyle.padding.horizontal) }

    public var pagerRest: CGFloat { LayoutEngine.pagerRest(self, page: selectedPage, width: pageWidth) }

    public func pagerOffset(showing x: CGFloat) -> CGFloat {
        rightToLeft ? x - pagerRest : pagerRest - x
    }

    package func placePager(offset: CGFloat, width: CGFloat) {
        pagerOffset = offset
        scrollOffset.x = LayoutEngine.pagerScroll(self, page: selectedPage, offset: offset, width: width)
    }

    package func pagerPosition(width: CGFloat) -> CGFloat { CGFloat(selectedPage) - pagerOffset / width }
}
