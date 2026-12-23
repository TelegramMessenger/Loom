enum LoomRaisedRetirement: Equatable {
    case remove(after: Double)
    case removeNow
    case fadeOut(Double)

    init(animation: Double, fade: Double, retiring: [Double], empty: Bool) {
        let longest = max(fade, retiring.max() ?? 0)
        if longest > 0 {
            self = .remove(after: longest + 0.02)
        } else if animation > 0, !empty {
            self = .fadeOut(animation)
        } else {
            self = .removeNow
        }
    }
}

enum LoomRaisedPrune: Equatable {
    static let tries = 20
    static let retryDelay = 0.1

    case keep
    case remove
    case retry(after: Double, tries: Int)

    init(used: Bool, empty: @autoclosure () -> Bool, delay: Double, tries: Int) {
        if used {
            self = .keep
        } else if empty() {
            self = .remove
        } else {
            self = tries > 0 ? .retry(after: delay + 0.05, tries: tries - 1) : .keep
        }
    }
}
