import Foundation
import LoomCore
import LoomCoreAnimation
import LoomLayoutPlans

enum NavigationLayout {
    private static let lock = NSLock()
    private static var planner = LoomLayoutPlan(document: LoomPlans.navigation)
    private static var style = planner.evaluate("metrics", [])

    static func install(_ tokens: [String: Int]) {
        let plan = LoomLayoutPlan(document: LoomPlans.navigation, tokens: .record(tokens.mapValues(Value.int)))
        let metrics = plan.evaluate("metrics", [])
        lock.lock()
        planner = plan
        style = metrics
        lock.unlock()
    }

    static var metrics: LoomRecord {
        lock.lock()
        defer { lock.unlock() }
        return style
    }

    static func evaluate(_ name: String, _ arguments: [Value]) -> LoomRecord {
        lock.lock()
        defer { lock.unlock() }
        return planner.evaluate(name, arguments)
    }

    static func pageX(_ x: CGFloat, width: CGFloat, in containerWidth: CGFloat, rightToLeft: Bool) -> CGFloat {
        evaluate("axis", [.double(x), .double(width), .double(containerWidth), .bool(rightToLeft)]).dimension("x")
    }

    static func retreat(width: CGFloat, fullSlide: Bool, shift: CGFloat?) -> CGFloat {
        evaluate("retreat", [.double(width), .bool(fullSlide), shift.map { .double($0) } ?? .null]).dimension("x")
    }

    static func swipePosition(delta: CGFloat, width: CGFloat, activeX: CGFloat, previousX: CGFloat, fullSlide: Bool) -> (position: CGFloat, previous: CGFloat, opacity: Float) {
        let frame = evaluate("swipe", [.double(delta), .double(width), .double(activeX), .double(previousX), .bool(fullSlide)])
        return (frame.dimension("position"), frame.dimension("previous"), Float(frame.dimension("opacity")))
    }

    static func spring(duration: TimeInterval) -> (mass: CGFloat, stiffness: CGFloat, damping: CGFloat, duration: TimeInterval, speed: Float, curve: String) {
        let style = metrics
        let base = Double(style.dimension("duration"))
        return (3, style.dimension("stiffness"), style.dimension("damping"), base, Float(base / duration), style.layoutName("springCurve"))
    }

    static func timing(duration: TimeInterval) -> LoomAnimationTiming {
        let spring = spring(duration: duration)
        return LoomAnimationTiming(kind: .spring(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, springDuration: spring.duration), duration: duration, delay: 0)
    }
}
