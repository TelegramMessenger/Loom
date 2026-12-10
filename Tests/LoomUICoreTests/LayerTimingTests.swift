import Foundation
import XCTest
@testable import LoomUICore
#if canImport(QuartzCore)
import QuartzCore
#endif

private final class AskingLayer: LoomCoreLayer {
    var asked: [String] = []

    override func action(forKey event: String) -> LoomAction? {
        asked.append(event)
        return super.action(forKey: event)
    }
}

final class LayerTimingTests: XCTestCase {
    private func chain() -> (LoomCoreLayer, LoomCoreLayer) {
        let parent = LoomCoreLayer(), child = LoomCoreLayer()
        parent.addSublayer(child)
        return (parent, child)
    }

    func testTimeRunsThroughEachLevel() {
        let root = LoomCoreLayer(), mid = LoomCoreLayer(), leaf = LoomCoreLayer()
        root.addSublayer(mid)
        mid.addSublayer(leaf)
        XCTAssertEqual(leaf.convertTime(100, from: nil), 100)
        mid.speed = 2
        mid.beginTime = 10
        mid.timeOffset = 3
        XCTAssertEqual(leaf.convertTime(100, from: nil), 183)
        XCTAssertEqual(mid.convertTime(100, from: nil), 183)
        leaf.speed = 0.5
        leaf.beginTime = 4
        XCTAssertEqual(leaf.convertTime(100, from: nil), 89.5)
        XCTAssertEqual(leaf.convertTime(89.5, to: nil), 100)
        XCTAssertEqual(leaf.convertTime(50, to: mid), 104)
        XCTAssertEqual(leaf.convertTime(50, from: mid), 23)
        let other = LoomCoreLayer()
        other.speed = 3
        XCTAssertEqual(other.convertTime(50, from: leaf), 181.5)
    }

    func testAPausedLayerHoldsItsOffsetAndCannotBeInverted() {
        let (parent, child) = chain()
        parent.speed = 0
        parent.timeOffset = 5
        XCTAssertEqual(parent.convertTime(100, from: nil), 5)
        XCTAssertEqual(child.convertTime(100, from: nil), 5)
        XCTAssertEqual(child.convertTime(7, to: nil), 0)
        XCTAssertEqual(parent.convertTime(7, to: nil), 0)
        parent.beginTime = 50
        XCTAssertEqual(parent.convertTime(20, from: nil), 0)
        XCTAssertEqual(parent.convertTime(80, from: nil), 5)
        let (reversed, _) = chain()
        reversed.speed = -1
        XCTAssertEqual(reversed.convertTime(100, from: nil), -100)
        reversed.timeOffset = 3
        XCTAssertEqual(reversed.convertTime(100, from: nil), -97)
        XCTAssertEqual(reversed.convertTime(5, to: nil), -2)
    }

    func testBeforeItsBeginTimeALayerIsAtZeroUnlessItFillsBackwards() {
        let (layer, _) = chain()
        layer.beginTime = 50
        XCTAssertEqual(layer.convertTime(20, from: nil), 0)
        layer.timeOffset = 2
        XCTAssertEqual(layer.convertTime(20, from: nil), 0)
        layer.fillMode = .backwards
        XCTAssertEqual(layer.convertTime(20, from: nil), 2)
        XCTAssertEqual(layer.convertTime(-10, to: nil), 38)
    }

    func testAFiniteDurationRepeatsReversesAndEnds() {
        let (layer, _) = chain()
        layer.duration = 10
        XCTAssertEqual(layer.convertTime(5, from: nil), 5)
        XCTAssertEqual(layer.convertTime(9.5, from: nil), 9.5)
        XCTAssertEqual(layer.convertTime(10, from: nil), 10 - 1e-6)
        XCTAssertEqual(layer.convertTime(25, from: nil), 0)
        layer.fillMode = .forwards
        XCTAssertEqual(layer.convertTime(25, from: nil), 10 - 1e-6)
        layer.fillMode = .removed
        layer.repeatCount = 2
        XCTAssertEqual(layer.convertTime(15, from: nil), 5)
        XCTAssertEqual(layer.convertTime(25, from: nil), 0)
        layer.autoreverses = true
        XCTAssertEqual(layer.convertTime(15, from: nil), 5)
        XCTAssertEqual(layer.convertTime(45, from: nil), 0)
        layer.autoreverses = false
        layer.repeatCount = 1.5
        XCTAssertEqual(layer.convertTime(14, from: nil), 4)
        XCTAssertEqual(layer.convertTime(16, from: nil), 0)
        layer.speed = 2
        XCTAssertEqual(layer.convertTime(7, from: nil), 4)
        XCTAssertEqual(layer.convertTime(8, from: nil), 0)
        layer.speed = 1
        layer.repeatCount = 0
        layer.repeatDuration = 25
        XCTAssertEqual(layer.convertTime(22, from: nil), 2)
        XCTAssertEqual(layer.convertTime(26, from: nil), 0)
        layer.repeatDuration = 0
        layer.timeOffset = 4
        XCTAssertEqual(layer.convertTime(8, from: nil), 2)
        let (parent, child) = chain()
        child.duration = 10
        child.beginTime = 5
        parent.speed = 2
        XCTAssertEqual(child.convertTime(6, from: nil), 7)
        XCTAssertEqual(child.convertTime(9, from: nil), 0)
    }

    func testRulesTheRandomChainsFound() {
        let (parent, child) = chain()
        parent.beginTime = 50
        child.timeOffset = 5
        child.fillMode = .both
        XCTAssertEqual(child.convertTime(20, from: nil), 0)
        let (plain, _) = chain()
        XCTAssertEqual(plain.convertTime(-10, from: nil), -10)
        plain.fillMode = .forwards
        XCTAssertEqual(plain.convertTime(-10, from: nil), 0)
        let (filled, under) = chain()
        filled.fillMode = .backwards
        under.beginTime = -4
        XCTAssertEqual(under.convertTime(-10, from: nil), 4)
        let (repeated, _) = chain()
        repeated.duration = 10
        repeated.repeatCount = 3
        repeated.repeatDuration = 12
        XCTAssertEqual(repeated.convertTime(11, from: nil), 1)
        XCTAssertEqual(repeated.convertTime(13, from: nil), 0)
        repeated.repeatCount = 1.5
        repeated.repeatDuration = 30
        XCTAssertEqual(repeated.convertTime(14, from: nil), 4)
        XCTAssertEqual(repeated.convertTime(16, from: nil), 0)
        let (reversed, _) = chain()
        reversed.duration = 10
        reversed.speed = -1
        XCTAssertEqual(reversed.convertTime(3, from: nil), 7)
        XCTAssertEqual(reversed.convertTime(12, from: nil), 0)
    }

    func testTimingKeysAreAskedUnderCoreAnimationsNames() {
        let layer = AskingLayer()
        XCTAssertEqual(layer.speed, 1)
        XCTAssertEqual(layer.duration, .infinity)
        XCTAssertEqual(layer.fillMode, .removed)
        XCTAssertEqual(layer.repeatCount, 0)
        layer.speed = 2
        layer.timeOffset = 1
        layer.beginTime = 3
        layer.duration = 4
        layer.repeatCount = 2
        layer.fillMode = .both
        layer.autoreverses = true
        layer.repeatDuration = 5
        layer.speed = 2
        XCTAssertEqual(layer.asked, ["speed", "timeOffset", "beginTime", "duration", "repeatCount", "fillMode", "autoreverses", "repeatDuration"])
    }

    #if canImport(QuartzCore)
    func testMatchesCoreAnimationOverRandomChains() {
        var generator = SystemRandomNumberGenerator()
        func random(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &generator) }
        func chance(_ p: Double) -> Bool { random(0...1) < p }
        let fills: [CAMediaTimingFillMode] = [.removed, .forwards, .backwards, .both]
        let ours: [LoomMediaTimingFillMode] = [.removed, .forwards, .backwards, .both]
        var downs = 0, ups = 0, clamped = 0, worst = 0.0
        for _ in 0..<2000 {
            var nodes: [LoomCoreLayer] = [], layers: [CALayer] = []
            var bounded = false
            for _ in 0..<Int.random(in: 1...4, using: &generator) {
                let n = LoomCoreLayer(), l = CALayer()
                let speed = chance(0.5) ? 1 : [0, 2, 0.5, -1, Float(random(-3...3))][Int.random(in: 0..<5, using: &generator)]
                n.speed = speed; l.speed = speed
                let begin = chance(0.5) ? 0 : random(-50...50)
                n.beginTime = begin; l.beginTime = begin
                let offset = chance(0.5) ? 0 : random(-20...20)
                n.timeOffset = offset; l.timeOffset = offset
                if chance(0.3) {
                    bounded = true
                    let duration = random(0.5...30)
                    n.duration = duration; l.duration = duration
                    if chance(0.4) { let r = Float(random(0.5...4)); n.repeatCount = r; l.repeatCount = r }
                    if chance(0.2) { let r = random(1...60); n.repeatDuration = r; l.repeatDuration = r }
                    if chance(0.3) { n.autoreverses = true; l.autoreverses = true }
                }
                let fill = Int.random(in: 0..<4, using: &generator)
                n.fillMode = ours[fill]; l.fillMode = fills[fill]
                if let parent = nodes.last { parent.addSublayer(n); layers.last!.addSublayer(l) }
                nodes.append(n); layers.append(l)
            }
            func atAnEnd(_ t: Double) -> Bool {
                nodes.contains { n in
                    guard n.duration.isFinite else { return false }
                    var timing = LoomLayerTiming()
                    timing.duration = n.duration
                    timing.repeatCount = n.repeatCount
                    timing.repeatDuration = n.repeatDuration
                    timing.autoreverses = n.autoreverses
                    let parent = n.superlayer?.convertTime(t, from: nil) ?? t
                    return parent >= n.beginTime && abs((parent - n.beginTime) * Double(n.speed)) >= timing.activeDuration - 1e-5
                }
            }
            for _ in 0..<10 {
                let t = random(-100...200)
                if atAnEnd(t) {
                    clamped += 1
                    continue
                }
                let a = nodes.last!.convertTime(t, from: nil), b = layers.last!.convertTime(t, from: nil)
                downs += 1
                worst = max(worst, abs(a - b) / max(1, abs(b)))
                XCTAssertEqual(a, b, accuracy: max(1e-5, 1e-9 * abs(b)), "down \(t)")
                guard !bounded else { continue }
                let c = nodes.last!.convertTime(t, to: nil), d = layers.last!.convertTime(t, to: nil)
                ups += 1
                XCTAssertEqual(c, d, accuracy: max(1e-5, 1e-6 * abs(d)), "up \(t)")
            }
        }
        print("layer timing: \(downs) down conversions worst \(worst), \(ups) up conversions, \(clamped) at an end skipped")
    }
    #endif
}
