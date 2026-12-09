import LoomPlatform
import LoomCore

public enum LoomHapticKind: String, CaseIterable {
    case generic
    case alignment
    case levelChange

    public init(name: String?) {
        self = name.flatMap(LoomHapticKind.init(rawValue:)) ?? .generic
    }

    var feedbackPattern: NSHapticFeedbackManager.FeedbackPattern {
        switch self {
        case .generic: return .generic
        case .alignment: return .alignment
        case .levelChange: return .levelChange
        }
    }
}

public enum LoomHapticTiming: String {
    case now
    case drawCompleted

    var performanceTime: NSHapticFeedbackManager.PerformanceTime {
        switch self {
        case .now: return .now
        case .drawCompleted: return .drawCompleted
        }
    }
}

public protocol LoomHapticPerformer: AnyObject {
    func perform(_ kind: LoomHapticKind, timing: LoomHapticTiming)
}

public final class LoomSystemHapticPerformer: LoomHapticPerformer {
    public init() {}

    public func perform(_ kind: LoomHapticKind, timing: LoomHapticTiming) {
        NSHapticFeedbackManager.defaultPerformer.perform(kind.feedbackPattern, performanceTime: timing.performanceTime)
    }
}

public struct LoomHapticBudget: Equatable {
    public var actionSeconds: Double?
    public var callsPerAction: Int
    public var tapsPerSecond: Int
    public var patternTaps: Int
    public var patternSeconds: Double
    public var minimumGapSeconds: Double

    public init(actionSeconds: Double?, callsPerAction: Int, tapsPerSecond: Int, patternTaps: Int, patternSeconds: Double, minimumGapSeconds: Double = 0.02) {
        self.actionSeconds = actionSeconds
        self.callsPerAction = callsPerAction
        self.tapsPerSecond = tapsPerSecond
        self.patternTaps = patternTaps
        self.patternSeconds = patternSeconds
        self.minimumGapSeconds = minimumGapSeconds
    }

    public static let plugin = LoomHapticBudget(actionSeconds: 2, callsPerAction: 4, tapsPerSecond: 8, patternTaps: 8, patternSeconds: 1)
    public static let app = LoomHapticBudget(actionSeconds: nil, callsPerAction: .max, tapsPerSecond: 30, patternTaps: 16, patternSeconds: 2)

    public static func of(_ trust: LoomTrust) -> LoomHapticBudget {
        trust == .app ? .app : .plugin
    }
}

public struct LoomHapticStep: Equatable {
    public var kind: LoomHapticKind
    public var delay: Double

    public init(kind: LoomHapticKind, delay: Double) {
        self.kind = kind
        self.delay = delay
    }
}

public struct LoomHapticGate: Equatable {
    public let budget: LoomHapticBudget
    public private(set) var performed = 0
    public private(set) var refusedCalls = 0
    public private(set) var refusedTaps = 0
    private var seenAction: UInt64 = 0
    private var actionCalls = 0
    private var recentTaps: [Double] = []

    public init(budget: LoomHapticBudget) {
        self.budget = budget
    }

    public mutating func admitCall(directInput: Bool, actions: UInt64, actionAge: Double) -> Bool {
        guard let window = budget.actionSeconds else { return true }
        guard actions != 0, directInput || (actionAge >= 0 && actionAge <= window) else {
            refusedCalls += 1
            return false
        }
        if actions != seenAction {
            seenAction = actions
            actionCalls = 0
        }
        guard actionCalls < budget.callsPerAction else {
            refusedCalls += 1
            return false
        }
        actionCalls += 1
        return true
    }

    public mutating func admitTap(at now: Double) -> Bool {
        recentTaps.removeAll { now - $0 >= 1 || now < $0 }
        guard recentTaps.count < budget.tapsPerSecond else {
            refusedTaps += 1
            return false
        }
        recentTaps.append(now)
        performed += 1
        return true
    }

    public static func steps(_ value: Value, budget: LoomHapticBudget) -> [LoomHapticStep] {
        guard let items = value.asList else { return [] }
        var steps: [LoomHapticStep] = []
        var at = 0.0
        var pause = 0.0
        for item in items {
            switch item {
            case let .string(name):
                let delay = steps.isEmpty ? pause : max(at + pause, (steps.last?.delay ?? 0) + budget.minimumGapSeconds)
                guard delay <= budget.patternSeconds, steps.count < budget.patternTaps else { return steps }
                steps.append(LoomHapticStep(kind: LoomHapticKind(name: name), delay: delay))
                at = delay
                pause = 0
            case .int, .double:
                guard let ms = item.asDouble, ms.isFinite else { continue }
                pause += min(max(ms, 0), budget.patternSeconds * 1000) / 1000
            default:
                continue
            }
        }
        return steps
    }
}

final class LoomHapticState {
    var gate: LoomHapticGate
    var pattern = 0

    init(budget: LoomHapticBudget) {
        gate = LoomHapticGate(budget: budget)
    }
}

public enum LoomHaptics {
    public static var performer: LoomHapticPerformer = LoomSystemHapticPerformer()
    public static var schedule: (Double, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    public static var presentedOverride: Bool?

    static let installed: Void = {
        LoomStandardLibrary.pluginActions["haptic.tap"] = { args, call in
            guard let view = call.origin as? LoomView else { return }
            let kind = LoomHapticKind(name: args.first?.asString)
            let timing = (args.count > 1 ? args[1].asString : nil).flatMap(LoomHapticTiming.init(rawValue:)) ?? .now
            view.playHaptic(kind, timing: timing)
        }
        LoomStandardLibrary.pluginActions["haptic.pattern"] = { args, call in
            guard let view = call.origin as? LoomView, let steps = args.first else { return }
            view.playHapticPattern(steps)
        }
    }()

    static var uptime: Double { ProcessInfo.processInfo.systemUptime }

    static func isPresented(_ view: LoomView) -> Bool {
        if let presentedOverride { return presentedOverride }
        return NSApplication.shared.isActive && view.loomIsVisible
    }
}

extension LoomView {
    public var hapticBudget: LoomHapticBudget {
        get { storedHapticBudget ?? LoomHapticBudget.of(trust) }
        set {
            storedHapticBudget = newValue
            hapticState = nil
        }
    }

    public var hapticGate: LoomHapticGate? { hapticState?.gate }

    private var hapticStateForBudget: LoomHapticState {
        let budget = hapticBudget
        if let state = hapticState, state.gate.budget == budget { return state }
        let state = LoomHapticState(budget: budget)
        hapticState = state
        return state
    }

    private func admitHapticCall(_ state: LoomHapticState) -> Bool {
        let runtime = self.runtime
        return state.gate.admitCall(directInput: runtime.isHandlingDirectInput, actions: runtime.userActions,
                                    actionAge: LoomHaptics.uptime - runtime.userActionUptime)
    }

    func playHaptic(_ kind: LoomHapticKind, timing: LoomHapticTiming) {
        guard LoomHaptics.isPresented(self) else { return }
        let state = hapticStateForBudget
        guard admitHapticCall(state) else { return }
        performHaptic(kind, timing: timing, state: state)
    }

    func playHapticPattern(_ value: Value) {
        guard LoomHaptics.isPresented(self) else { return }
        let state = hapticStateForBudget
        let steps = LoomHapticGate.steps(value, budget: state.gate.budget)
        guard !steps.isEmpty, admitHapticCall(state) else { return }
        state.pattern += 1
        let pattern = state.pattern
        for step in steps {
            guard step.delay > 0 else {
                performHaptic(step.kind, timing: .now, state: state)
                continue
            }
            LoomHaptics.schedule(step.delay) { [weak self, weak state] in
                guard let self, let state, self.hapticState === state, state.pattern == pattern, LoomHaptics.isPresented(self) else { return }
                self.performHaptic(step.kind, timing: .now, state: state)
            }
        }
    }

    private func performHaptic(_ kind: LoomHapticKind, timing: LoomHapticTiming, state: LoomHapticState) {
        guard state.gate.admitTap(at: LoomHaptics.uptime) else { return }
        LoomHaptics.performer.perform(kind, timing: timing)
    }
}
