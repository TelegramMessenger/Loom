#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomView {
    static func cursor(named name: String) -> NSCursor? {
        switch name {
        case "arrow": return .arrow
        case "pointingHand", "pointer": return .pointingHand
        case "iBeam", "text": return .iBeam
        case "iBeamVertical": return .iBeamCursorForVerticalLayout
        case "crosshair": return .crosshair
        case "openHand": return .openHand
        case "closedHand": return .closedHand
        case "resizeLeftRight": return .resizeLeftRight
        case "resizeUpDown": return .resizeUpDown
        case "resizeLeft": return .resizeLeft
        case "resizeRight": return .resizeRight
        case "resizeUp": return .resizeUp
        case "resizeDown": return .resizeDown
        case "operationNotAllowed": return .operationNotAllowed
        case "dragCopy": return .dragCopy
        case "dragLink": return .dragLink
        case "contextualMenu": return .contextualMenu
        case "disappearingItem": return .disappearingItem
        case "resizeNorthWestSouthEast": return systemCursor("_windowResizeNorthWestSouthEastCursor")
        case "resizeNorthEastSouthWest": return systemCursor("_windowResizeNorthEastSouthWestCursor")
        default: return nil
        }
    }

    private static func systemCursor(_ selector: String) -> NSCursor? {
        let sel = NSSelectorFromString(selector)
        guard NSCursor.responds(to: sel) else { return nil }
        return NSCursor.perform(sel)?.takeUnretainedValue() as? NSCursor
    }

    func elementCursor(at p: CGPoint) -> NSCursor? {
        guard let (e, _) = hit(runtime.root, p, { !$0.style.cursor.isEmpty }) else { return nil }
        return LoomView.cursor(named: e.style.cursor)
    }
}
#endif
