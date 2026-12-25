import CLoomHost
import LoomCore

enum CursorName {
    static func kind(_ name: String) -> UInt32 {
        guard let cursor = LoomCursorName(named: name) else { return UInt32(LOOM_CURSOR_ARROW) }
        let kind = switch cursor {
        case .pointingHand: LOOM_CURSOR_POINTING_HAND
        case .iBeam: LOOM_CURSOR_I_BEAM
        case .iBeamVertical: LOOM_CURSOR_I_BEAM_VERTICAL
        case .openHand: LOOM_CURSOR_OPEN_HAND
        case .closedHand: LOOM_CURSOR_CLOSED_HAND
        case .crosshair: LOOM_CURSOR_CROSSHAIR
        case .resizeLeftRight: LOOM_CURSOR_RESIZE_LEFT_RIGHT
        case .resizeUpDown: LOOM_CURSOR_RESIZE_UP_DOWN
        case .resizeLeft: LOOM_CURSOR_RESIZE_LEFT
        case .resizeRight: LOOM_CURSOR_RESIZE_RIGHT
        case .resizeUp: LOOM_CURSOR_RESIZE_UP
        case .resizeDown: LOOM_CURSOR_RESIZE_DOWN
        case .resizeNorthWestSouthEast: LOOM_CURSOR_RESIZE_NWSE
        case .resizeNorthEastSouthWest: LOOM_CURSOR_RESIZE_NESW
        case .operationNotAllowed: LOOM_CURSOR_NOT_ALLOWED
        case .dragCopy: LOOM_CURSOR_DRAG_COPY
        case .dragLink: LOOM_CURSOR_DRAG_LINK
        case .contextualMenu: LOOM_CURSOR_CONTEXTUAL_MENU
        case .arrow, .disappearingItem: LOOM_CURSOR_ARROW
        }
        return UInt32(kind)
    }
}
