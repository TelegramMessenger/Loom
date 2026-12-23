import LoomCore

public enum LoomHapticKind: String, CaseIterable {
    case generic
    case alignment
    case levelChange

    public init(name: String?) {
        self = name.flatMap(LoomHapticKind.init(rawValue:)) ?? .generic
    }
}

public enum LoomHapticTiming: String {
    case now
    case drawCompleted
}

public protocol LoomHapticPerformer: AnyObject {
    func perform(_ kind: LoomHapticKind, timing: LoomHapticTiming)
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
