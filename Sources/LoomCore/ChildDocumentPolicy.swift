import Foundation

public enum LoomChildDocumentPolicy {
    @discardableResult
    public static func writeChanges(from previous: Value, to next: Value, set: (String, Value) -> Void) -> Bool {
        guard case let .record(fields) = next else { return false }
        let old: LoomRecord?
        if case let .record(record) = previous { old = record } else { old = nil }
        var changed = false
        for (name, value) in fields where !isSame(old?[name], value) {
            set(name, value)
            changed = true
        }
        return changed
    }

    private static func isSame(_ previous: Value?, _ next: Value) -> Bool {
        guard let previous else { return false }
        return previous == next || KConstant.identical(previous, next)
    }

    public static func shouldApplyTheme(previous: Int?, next: Int) -> Bool {
        previous != nil && previous != next
    }

    public static func measurementWidth(_ maxWidth: CGFloat) -> CGFloat {
        maxWidth.isFinite ? maxWidth : 10_000
    }
}
