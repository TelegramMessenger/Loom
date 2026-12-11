import Foundation

public final class LoomTransactionCompletion {
    fileprivate let block: () -> Void
    fileprivate var pending = 0
    fileprivate var sealed = false
    fileprivate var fired = false

    fileprivate init(_ block: @escaping () -> Void) {
        self.block = block
    }

    fileprivate func fireIfDone() {
        guard sealed, pending == 0, !fired else { return }
        fired = true
        block()
    }
}

package protocol LoomTransactionParticipant: AnyObject {
    func transactionDidCommit(at time: Double)
}

public final class LoomTransaction {
    private struct Frame {
        let isImplicit: Bool
        var duration: Double?
        var timingFunction: LoomMediaTimingFunction??
        var disableActions: Bool?
        var completion: LoomTransactionCompletion?
        var completions: [LoomTransactionCompletion] = []

        init(isImplicit: Bool) {
            self.isImplicit = isImplicit
        }
    }

    private final class Stack {
        var frames: [Frame] = []
        var participants: [LoomTransactionParticipant] = []
        var implicitScheduled = false
        var commits = 0
    }

    private static let main = Stack()
    private static let key = "LoomTransaction.stack"

    package static var schedule: (@escaping () -> Void) -> Void = { _ in }
    package static var willCommit: (() -> Void)?
    package static var didCommit: (() -> Void)?
    package static var commits: Int { main.commits }
    package static var now: () -> Double = { LoomCACurrentMediaTime() }

    private static var stack: Stack {
        if Thread.isMainThread { return main }
        let dictionary = Thread.current.threadDictionary
        if let stack = dictionary[key] as? Stack { return stack }
        let stack = Stack()
        dictionary[key] = stack
        return stack
    }

    private init() {}

    public static func begin() {
        stack.frames.append(Frame(isImplicit: false))
    }

    public static func commit() {
        let stack = stack
        guard let index = stack.frames.lastIndex(where: { !$0.isImplicit }) else { return }
        if stack.frames.count == 1 { willCommit?() }
        let frame = stack.frames.remove(at: index)
        seal(frame)
        if stack.frames.isEmpty {
            deliver(stack)
        } else if stack.frames.count == 1, stack.frames[0].isImplicit {
            scheduleImplicitCommit(stack)
        }
    }

    public static func flush() {
        let stack = stack
        guard stack.frames.count == 1, stack.frames[0].isImplicit else { return }
        willCommit?()
        let frame = stack.frames.removeLast()
        seal(frame)
        deliver(stack)
    }

    public static func animationDuration() -> Double {
        for frame in stack.frames.reversed() {
            if let duration = frame.duration { return duration }
        }
        return 0.25
    }

    public static func setAnimationDuration(_ duration: Double) {
        update { $0.duration = duration }
    }

    public static func animationTimingFunction() -> LoomMediaTimingFunction? {
        for frame in stack.frames.reversed() {
            if let function = frame.timingFunction { return function }
        }
        return nil
    }

    public static func setAnimationTimingFunction(_ function: LoomMediaTimingFunction?) {
        update { $0.timingFunction = .some(function) }
    }

    public static func disableActions() -> Bool {
        let frames = stack.frames
        var index = frames.count
        while index > 0 {
            index -= 1
            if let disable = frames[index].disableActions { return disable }
        }
        return false
    }

    public static func setDisableActions(_ disable: Bool) {
        update { $0.disableActions = disable }
    }

    public static func completionBlock() -> (() -> Void)? {
        stack.frames.last?.completion?.block
    }

    public static func setCompletionBlock(_ block: (() -> Void)?) {
        update { frame in
            guard let block else {
                frame.completion = nil
                return
            }
            let completion = LoomTransactionCompletion(block)
            frame.completion = completion
            frame.completions.append(completion)
        }
    }

    package static func participate(_ participant: LoomTransactionParticipant) {
        let stack = stack
        if stack.frames.isEmpty {
            stack.frames.append(Frame(isImplicit: true))
            scheduleImplicitCommit(stack)
        }
        stack.participants.append(participant)
    }

    package static func animationStarted() -> [LoomTransactionCompletion] {
        let stack = stack
        var completions: [LoomTransactionCompletion] = []
        for frame in stack.frames.reversed() {
            guard let completion = frame.completion else { continue }
            completion.pending += 1
            completions.append(completion)
        }
        return completions
    }

    package static func animationStopped(_ completions: [LoomTransactionCompletion]) {
        for completion in completions {
            completion.pending -= 1
            completion.fireIfDone()
        }
    }

    private static func update(_ change: (inout Frame) -> Void) {
        let stack = stack
        if stack.frames.isEmpty {
            stack.frames.append(Frame(isImplicit: true))
            scheduleImplicitCommit(stack)
        }
        change(&stack.frames[stack.frames.count - 1])
    }

    private static func seal(_ frame: Frame) {
        for completion in frame.completions {
            completion.sealed = true
            if completion.pending == 0 {
                schedule { completion.fireIfDone() }
            }
        }
    }

    private static func deliver(_ stack: Stack) {
        guard !stack.participants.isEmpty else { return }
        let participants = stack.participants
        stack.participants = []
        stack.commits += 1
        let time = now()
        for participant in participants {
            participant.transactionDidCommit(at: time)
        }
        if stack === main { didCommit?() }
    }

    private static func scheduleImplicitCommit(_ stack: Stack) {
        guard !stack.implicitScheduled else { return }
        stack.implicitScheduled = true
        schedule {
            stack.implicitScheduled = false
            guard let last = stack.frames.last else { return }
            if stack.frames.count == 1, last.isImplicit {
                willCommit?()
                let frame = stack.frames.removeLast()
                seal(frame)
                deliver(stack)
            }
        }
    }
}
