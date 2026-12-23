import Foundation

package enum LoomRaisedPlane: CaseIterable {
    case below, overMedia, above

    package enum Press: Equatable {
        case passes
        case overScroll
        case hostedFirst
    }

    package static let belowZ: CGFloat = -1000

    package var clips: Bool { self != .overMedia }
    package var fillsHost: Bool { self == .below }
    package var answers: Bool { self != .below }

    package func press(isHidden: Bool, isOwned: Bool, hasScroll: Bool) -> Press {
        guard answers, isOwned, !isHidden else { return .passes }
        guard self == .overMedia else { return .hostedFirst }
        return hasScroll ? .overScroll : .passes
    }
}
