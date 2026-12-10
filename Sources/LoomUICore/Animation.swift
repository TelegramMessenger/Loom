import Foundation

public struct LoomMediaTimingFillMode: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let removed = LoomMediaTimingFillMode(rawValue: "removed")
    public static let forwards = LoomMediaTimingFillMode(rawValue: "forwards")
    public static let backwards = LoomMediaTimingFillMode(rawValue: "backwards")
    public static let both = LoomMediaTimingFillMode(rawValue: "both")
}

public struct LoomAnimationCalculationMode: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let linear = LoomAnimationCalculationMode(rawValue: "linear")
    public static let discrete = LoomAnimationCalculationMode(rawValue: "discrete")
    public static let paced = LoomAnimationCalculationMode(rawValue: "paced")
    public static let cubic = LoomAnimationCalculationMode(rawValue: "cubic")
    public static let cubicPaced = LoomAnimationCalculationMode(rawValue: "cubicPaced")
}

public struct LoomTransitionType: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let fade = LoomTransitionType(rawValue: "fade")
    public static let moveIn = LoomTransitionType(rawValue: "moveIn")
    public static let push = LoomTransitionType(rawValue: "push")
    public static let reveal = LoomTransitionType(rawValue: "reveal")
}

public struct LoomTransitionSubtype: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let fromRight = LoomTransitionSubtype(rawValue: "fromRight")
    public static let fromLeft = LoomTransitionSubtype(rawValue: "fromLeft")
    public static let fromTop = LoomTransitionSubtype(rawValue: "fromTop")
    public static let fromBottom = LoomTransitionSubtype(rawValue: "fromBottom")
}

public let LoomTransitionKey = "transition"

public protocol LoomAnimationDelegate: AnyObject {
    func animationDidStart(_ anim: LoomAnimation)
    func animationDidStop(_ anim: LoomAnimation, finished flag: Bool)
}

extension LoomAnimationDelegate {
    public func animationDidStart(_ anim: LoomAnimation) {}
    public func animationDidStop(_ anim: LoomAnimation, finished flag: Bool) {}
}

open class LoomAnimation {
    public var beginTime: TimeInterval = 0
    public var duration: TimeInterval = 0
    public var speed: Float = 1
    public var timeOffset: TimeInterval = 0
    public var repeatCount: Float = 0
    public var repeatDuration: TimeInterval = 0
    public var autoreverses = false
    public var fillMode = LoomMediaTimingFillMode.removed
    public var timingFunction: LoomMediaTimingFunction?
    public var delegate: LoomAnimationDelegate?
    public var isRemovedOnCompletion = true
    public var preferredFrameRateRange = LoomFrameRateRange.default
    private var extra: [String: Any] = [:]

    public required init() {}

    public func copy() -> Any {
        let c = type(of: self).init()
        c.assign(from: self)
        return c
    }

    public func value(forKey key: String) -> Any? {
        if let known = property(key) { return known }
        return extra[key]
    }

    public func setValue(_ value: Any?, forKey key: String) {
        if setProperty(key, value) { return }
        extra[key] = value
    }

    func assign(from other: LoomAnimation) {
        beginTime = other.beginTime
        duration = other.duration
        speed = other.speed
        timeOffset = other.timeOffset
        repeatCount = other.repeatCount
        repeatDuration = other.repeatDuration
        autoreverses = other.autoreverses
        fillMode = other.fillMode
        timingFunction = other.timingFunction
        delegate = other.delegate
        isRemovedOnCompletion = other.isRemovedOnCompletion
        preferredFrameRateRange = other.preferredFrameRateRange
        extra = other.extra
    }

    func property(_ key: String) -> Any?? {
        switch key {
        case "beginTime": return NSNumber(value: beginTime)
        case "duration": return NSNumber(value: duration)
        case "speed": return NSNumber(value: speed)
        case "timeOffset": return NSNumber(value: timeOffset)
        case "repeatCount": return NSNumber(value: repeatCount)
        case "repeatDuration": return NSNumber(value: repeatDuration)
        case "autoreverses": return NSNumber(value: autoreverses)
        case "fillMode": return fillMode.rawValue
        case "timingFunction": return .some(timingFunction)
        case "delegate": return .some(delegate)
        case "removedOnCompletion": return NSNumber(value: isRemovedOnCompletion)
        default: return nil
        }
    }

    func setProperty(_ key: String, _ value: Any?) -> Bool {
        switch key {
        case "beginTime": beginTime = Self.number(value)
        case "duration": duration = Self.number(value)
        case "speed": speed = Float(Self.number(value))
        case "timeOffset": timeOffset = Self.number(value)
        case "repeatCount": repeatCount = Float(Self.number(value))
        case "repeatDuration": repeatDuration = Self.number(value)
        case "autoreverses": autoreverses = Self.number(value) != 0
        case "fillMode": fillMode = (value as? String).map(LoomMediaTimingFillMode.init(rawValue:)) ?? (value as? LoomMediaTimingFillMode) ?? .removed
        case "timingFunction": timingFunction = value as? LoomMediaTimingFunction
        case "delegate": delegate = value as? LoomAnimationDelegate
        case "removedOnCompletion": isRemovedOnCompletion = Self.number(value) != 0
        default: return false
        }
        return true
    }

    static func number(_ value: Any?) -> Double {
        switch value {
        case let v as Double: return v
        case let v as Float: return Double(v)
        case let v as CGFloat: return Double(v)
        case let v as Int: return Double(v)
        case let v as Bool: return v ? 1 : 0
        case let v as NSNumber: return v.doubleValue
        default: return 0
        }
    }
}

open class LoomPropertyAnimation: LoomAnimation {
    public var keyPath: String?
    public var isAdditive = false
    public var isCumulative = false

    public required init() {}

    public convenience init(keyPath: String?) {
        self.init()
        self.keyPath = keyPath
    }

    override func assign(from other: LoomAnimation) {
        super.assign(from: other)
        guard let other = other as? LoomPropertyAnimation else { return }
        keyPath = other.keyPath
        isAdditive = other.isAdditive
        isCumulative = other.isCumulative
    }

    override func property(_ key: String) -> Any?? {
        switch key {
        case "keyPath": return .some(keyPath)
        case "additive": return NSNumber(value: isAdditive)
        case "cumulative": return NSNumber(value: isCumulative)
        default: return super.property(key)
        }
    }

    override func setProperty(_ key: String, _ value: Any?) -> Bool {
        switch key {
        case "keyPath": keyPath = value as? String
        case "additive": isAdditive = Self.number(value) != 0
        case "cumulative": isCumulative = Self.number(value) != 0
        default: return super.setProperty(key, value)
        }
        return true
    }
}

open class LoomBasicAnimation: LoomPropertyAnimation {
    public var fromValue: Any?
    public var toValue: Any?
    public var byValue: Any?

    public required init() {}

    override func assign(from other: LoomAnimation) {
        super.assign(from: other)
        guard let other = other as? LoomBasicAnimation else { return }
        fromValue = other.fromValue
        toValue = other.toValue
        byValue = other.byValue
    }

    override func property(_ key: String) -> Any?? {
        switch key {
        case "fromValue": return .some(fromValue)
        case "toValue": return .some(toValue)
        case "byValue": return .some(byValue)
        default: return super.property(key)
        }
    }

    override func setProperty(_ key: String, _ value: Any?) -> Bool {
        switch key {
        case "fromValue": fromValue = value
        case "toValue": toValue = value
        case "byValue": byValue = value
        default: return super.setProperty(key, value)
        }
        return true
    }
}

open class LoomSpringAnimation: LoomBasicAnimation {
    public var mass: CGFloat {
        get { springMass }
        set { springMass = newValue > 0 ? newValue : 1 }
    }

    public var stiffness: CGFloat {
        get { springStiffness }
        set { springStiffness = newValue > 0 ? newValue : 100 }
    }

    public var damping: CGFloat {
        get { springDamping }
        set { springDamping = newValue >= 0 ? newValue : 10 }
    }

    public var initialVelocity: CGFloat = 0
    private var springMass: CGFloat = 1
    private var springStiffness: CGFloat = 100
    private var springDamping: CGFloat = 10

    public required init() {}

    public var settlingDuration: TimeInterval {
        let m = Double(mass), k = Double(stiffness), d = Double(damping), v = Double(initialVelocity)
        let w = (k / m).squareRoot()
        let zeta = d / (2 * (k * m).squareRoot())
        if zeta < 1 {
            let decay = zeta * w
            guard decay > 0 else { return Double(Float.greatestFiniteMagnitude) }
            let wd = w * (1 - zeta * zeta).squareRoot()
            let reach = 1 + abs((decay - v) / wd)
            return (log(reach) - log(Self.settledDeviation)) / decay
        }
        let turn = -v / (w * (w - v))
        let swingsBack = turn > 0 && abs(Self.criticalDeviation(turn, w, v)) >= Self.settledDeviation
        var t = 0.0
        repeat {
            t += 0.1
        } while abs(Self.criticalDeviation(t, w, v)) >= Self.settledDeviation || (swingsBack && t < turn)
        return t
    }

    static func criticalDeviation(_ t: Double, _ w: Double, _ v: Double) -> Double {
        exp(-w * t) * (1 + (w - v) * t)
    }

    static let settledDeviation = 0.001

    override func assign(from other: LoomAnimation) {
        super.assign(from: other)
        guard let other = other as? LoomSpringAnimation else { return }
        springMass = other.springMass
        springStiffness = other.springStiffness
        springDamping = other.springDamping
        initialVelocity = other.initialVelocity
    }

    override func property(_ key: String) -> Any?? {
        switch key {
        case "mass": return NSNumber(value: Double(mass))
        case "stiffness": return NSNumber(value: Double(stiffness))
        case "damping": return NSNumber(value: Double(damping))
        case "initialVelocity": return NSNumber(value: Double(initialVelocity))
        case "settlingDuration": return NSNumber(value: settlingDuration)
        default: return super.property(key)
        }
    }

    override func setProperty(_ key: String, _ value: Any?) -> Bool {
        switch key {
        case "mass": mass = CGFloat(Self.number(value))
        case "stiffness": stiffness = CGFloat(Self.number(value))
        case "damping": damping = CGFloat(Self.number(value))
        case "initialVelocity": initialVelocity = CGFloat(Self.number(value))
        default: return super.setProperty(key, value)
        }
        return true
    }
}

open class LoomKeyframeAnimation: LoomPropertyAnimation {
    public var values: [Any]?
    public var path: LoomPath?
    public var keyTimes: [NSNumber]?
    public var timingFunctions: [LoomMediaTimingFunction]?
    public var calculationMode = LoomAnimationCalculationMode.linear

    public required init() {}

    override func assign(from other: LoomAnimation) {
        super.assign(from: other)
        guard let other = other as? LoomKeyframeAnimation else { return }
        values = other.values
        path = other.path
        keyTimes = other.keyTimes
        timingFunctions = other.timingFunctions
        calculationMode = other.calculationMode
    }

    override func property(_ key: String) -> Any?? {
        switch key {
        case "values": return .some(values)
        case "path": return .some(path)
        case "keyTimes": return .some(keyTimes)
        case "timingFunctions": return .some(timingFunctions)
        case "calculationMode": return calculationMode.rawValue
        default: return super.property(key)
        }
    }

    override func setProperty(_ key: String, _ value: Any?) -> Bool {
        switch key {
        case "values": values = value as? [Any]
        case "path": path = value as? LoomPath
        case "keyTimes": keyTimes = value as? [NSNumber]
        case "timingFunctions": timingFunctions = value as? [LoomMediaTimingFunction]
        case "calculationMode": calculationMode = (value as? String).map(LoomAnimationCalculationMode.init(rawValue:)) ?? (value as? LoomAnimationCalculationMode) ?? .linear
        default: return super.setProperty(key, value)
        }
        return true
    }
}

open class LoomAnimationGroup: LoomAnimation {
    public var animations: [LoomAnimation]?

    public required init() {}

    override func assign(from other: LoomAnimation) {
        super.assign(from: other)
        guard let other = other as? LoomAnimationGroup else { return }
        animations = other.animations
    }

    override func property(_ key: String) -> Any?? {
        key == "animations" ? .some(animations) : super.property(key)
    }

    override func setProperty(_ key: String, _ value: Any?) -> Bool {
        guard key == "animations" else { return super.setProperty(key, value) }
        animations = value as? [LoomAnimation]
        return true
    }
}

open class LoomTransition: LoomAnimation {
    public var type = LoomTransitionType.fade
    public var subtype: LoomTransitionSubtype?
    public var startProgress: Float = 0
    public var endProgress: Float = 1

    public required init() {}

    override func assign(from other: LoomAnimation) {
        super.assign(from: other)
        guard let other = other as? LoomTransition else { return }
        type = other.type
        subtype = other.subtype
        startProgress = other.startProgress
        endProgress = other.endProgress
    }

    override func property(_ key: String) -> Any?? {
        switch key {
        case "type": return type.rawValue
        case "subtype": return .some(subtype?.rawValue)
        case "startProgress": return NSNumber(value: startProgress)
        case "endProgress": return NSNumber(value: endProgress)
        default: return super.property(key)
        }
    }

    override func setProperty(_ key: String, _ value: Any?) -> Bool {
        switch key {
        case "type": type = (value as? String).map(LoomTransitionType.init(rawValue:)) ?? (value as? LoomTransitionType) ?? .fade
        case "subtype": subtype = (value as? String).map(LoomTransitionSubtype.init(rawValue:)) ?? (value as? LoomTransitionSubtype)
        case "startProgress": startProgress = Float(Self.number(value))
        case "endProgress": endProgress = Float(Self.number(value))
        default: return super.setProperty(key, value)
        }
        return true
    }
}
