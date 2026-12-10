#if os(macOS)
import AppKit
import LoomUICore

extension LoomCursor {
    var nsCursor: NSCursor? {
        switch self {
        case .arrow: return .arrow
        case .pointingHand: return .pointingHand
        case .iBeam: return .iBeam
        case .iBeamVertical: return .iBeamCursorForVerticalLayout
        case .crosshair: return .crosshair
        case .openHand: return .openHand
        case .closedHand: return .closedHand
        case .resizeLeftRight: return .resizeLeftRight
        case .resizeUpDown: return .resizeUpDown
        case .resizeLeft: return .resizeLeft
        case .resizeRight: return .resizeRight
        case .resizeUp: return .resizeUp
        case .resizeDown: return .resizeDown
        case .operationNotAllowed: return .operationNotAllowed
        case .dragCopy: return .dragCopy
        case .dragLink: return .dragLink
        case .contextualMenu: return .contextualMenu
        case .disappearingItem: return .disappearingItem
        case .resizeNorthWestSouthEast: return Self.systemCursor("_windowResizeNorthWestSouthEastCursor")
        case .resizeNorthEastSouthWest: return Self.systemCursor("_windowResizeNorthEastSouthWestCursor")
        }
    }

    private static func systemCursor(_ selector: String) -> NSCursor? {
        let sel = NSSelectorFromString(selector)
        guard NSCursor.responds(to: sel) else { return nil }
        return NSCursor.perform(sel)?.takeUnretainedValue() as? NSCursor
    }
}

extension LoomView {
    static func cursor(named name: String) -> NSCursor? {
        LoomCursor(named: name)?.nsCursor
    }
}
#endif
