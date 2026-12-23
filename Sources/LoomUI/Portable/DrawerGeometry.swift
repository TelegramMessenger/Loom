import Foundation

struct DrawerGeometry {
    let size: CGSize
    let maximumPanelWidth: CGFloat
    let minimumGap: CGFloat
    let rightToLeft: Bool

    var panelWidth: CGFloat { min(maximumPanelWidth, max(0, size.width - minimumGap)) }

    var panelFrame: CGRect {
        CGRect(x: rightToLeft ? size.width - panelWidth : 0, y: 0, width: panelWidth, height: size.height)
    }

    var closedOffset: CGFloat { (rightToLeft ? 1 : -1) * panelWidth }
}
