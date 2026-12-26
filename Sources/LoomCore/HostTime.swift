import Foundation

package struct LoomHostTime {
    private static let precision = 1e-6

    let now: () -> Double
    package var timerIdentifier: (() -> String)?
    let date: () -> Double
    let wait: (Double, @escaping () -> Void) -> () -> Void

    package init(now: @escaping () -> Double, date: @escaping () -> Double, wait: @escaping (Double, @escaping () -> Void) -> () -> Void) {
        self.now = now
        self.date = date
        self.wait = wait
    }

    func clock(_ interval: Double, aligned: Bool, fire: @escaping () -> Bool) -> () -> Void {
        var due = now() + (aligned ? interval - date().truncatingRemainder(dividingBy: interval) : interval)
        var cancel: () -> Void = {}
        var stopped = false
        func arm() {
            cancel = wait(max(0, due - now() - Self.precision)) {
                guard !stopped else { return }
                due += (max(0, (now() - due) / interval).rounded(.down) + 1) * interval
                if fire(), !stopped { arm() }
            }
        }
        arm()
        return {
            stopped = true
            cancel()
        }
    }
}
