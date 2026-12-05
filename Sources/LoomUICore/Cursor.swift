public enum LoomCursor: String, Sendable, CaseIterable {
    case arrow
    case pointingHand
    case iBeam
    case iBeamVertical
    case crosshair
    case openHand
    case closedHand
    case resizeLeftRight
    case resizeUpDown
    case resizeLeft
    case resizeRight
    case resizeUp
    case resizeDown
    case operationNotAllowed
    case dragCopy
    case dragLink
    case contextualMenu
    case disappearingItem
    case resizeNorthWestSouthEast
    case resizeNorthEastSouthWest

    public init?(named name: String) {
        switch name {
        case "pointer": self = .pointingHand
        case "text": self = .iBeam
        default: self.init(rawValue: name)
        }
    }
}
