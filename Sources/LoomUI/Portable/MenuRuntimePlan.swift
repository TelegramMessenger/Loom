import Foundation
import LoomCore
import LoomGeometry

public enum LoomMenuRuntimePlan {
    public static let minWidth: CGFloat = LoomMenuSubtree.minWidth
    public static let clickMaxHeight: CGFloat = LoomMenuSubtree.clickMaxHeight
    public static let hoverMaxHeight: CGFloat = LoomMenuSubtree.hoverMaxHeight
    public static let submenuDelay: Double = LoomMenuSubtree.openDelay
    public static let submenuCancelDelay: Double = LoomMenuSubtree.closeDelay
    public static let searchReset: Double = LoomMenuKeyboard.searchReset
    public static let hoverDelay: Double = LoomMenuSubtree.hoverDelay

    public static func maxHeight(isClick: Bool) -> CGFloat {
        isClick ? clickMaxHeight : hoverMaxHeight
    }

    public static func shouldToggleScrolls(current: Bool, next: Bool) -> Bool {
        current != next
    }
}
