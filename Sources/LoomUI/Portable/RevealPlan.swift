import Foundation

extension LoomRevealGeometry {
    func shows(rowY: CGFloat, rowHeight: CGFloat, offset: CGFloat) -> Bool {
        let roundedBottom = (rowY + offset - insetTop).rounded() + rowHeight + insetTop - offset
        return rowY >= 0 && rowY + rowHeight <= viewport && (insetBottom == 0 || roundedBottom <= viewport - insetBottom)
    }
}
