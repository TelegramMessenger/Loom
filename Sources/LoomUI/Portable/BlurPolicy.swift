import Foundation

public enum LoomBlurPolicy {
    public enum UpdateAction: Equatable, Sendable {
        case skip
        case remove
        case setStatic
        case animate
    }

    public static func updateAction(
        isUnchanged: Bool,
        hasCurve: Bool,
        shouldRemoveBlur: @autoclosure () -> Bool
    ) -> UpdateAction {
        if isUnchanged {
            return .skip
        }
        guard hasCurve else {
            return shouldRemoveBlur() ? .remove : .setStatic
        }
        return .animate
    }
}
