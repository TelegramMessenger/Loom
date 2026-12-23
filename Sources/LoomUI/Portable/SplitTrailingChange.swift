struct LoomSplitTrailingPanes: Equatable {
    enum Request: Equatable {
        case close
        case current
        case hiding
        case other
    }

    enum Step: Equatable {
        case ignore
        case queue
        case suspend(notifies: Bool)
        case change
    }

    var hasCurrent = false
    var hasHiding = false
    var hasOutgoing = false
    var isShown = false
    var isSuspended = false

    func step(_ request: Request, isCovered: () -> Bool) -> Step {
        if request == .close, !hasCurrent, !hasHiding, !hasOutgoing, !isShown { return .ignore }
        if hasOutgoing { return .queue }
        return request == .close && hasCurrent && isCovered() ? .suspend(notifies: !isSuspended) : .change
    }
}

struct LoomSplitTrailingChange: Equatable {
    enum Leaving: Equatable {
        case stay
        case replace
        case hide
        case remove
    }

    let leaving: Leaving
    let returnsHiding: Bool
    let removesHiding: Bool
    let resumes: Bool

    init(_ request: LoomSplitTrailingPanes.Request, panes: LoomSplitTrailingPanes, isDocked: () -> Bool, slides: () -> Bool) {
        if !panes.hasCurrent || request == .current {
            leaving = .stay
        } else if request == .close {
            leaving = isDocked() ? .hide : .remove
        } else {
            leaving = slides() ? .replace : .remove
        }
        returnsHiding = request == .hiding
        removesHiding = panes.hasHiding && request != .close && request != .hiding
        resumes = panes.isSuspended && request != .close
    }
}
