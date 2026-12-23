import Foundation
import LoomGeometry

struct LoomVisibleRectObservation {
    var observers: [NSObjectProtocol] = []
    private var last: CGRect?

    mutating func removeObservers() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }

    mutating func restart(attached: Bool, hasCallback: Bool) -> Bool {
        removeObservers()
        guard attached && hasCallback else {
            last = nil
            return false
        }
        return true
    }

    mutating func update(_ rect: CGRect) -> Bool {
        guard last != rect else { return false }
        last = rect
        return true
    }
}
