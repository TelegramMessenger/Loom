import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class AnimatedProbe: LoomNativeAnimatedControl {
    let view = NSView()
    var applied: [[String: Double]] = []
    var events: [(String, [Value])] = []
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func apply(_ values: [String: Double]) { applied.append(values) }
    func handle(event name: String, arguments: [Value]) { events.append((name, arguments)) }
}

@MainActor
final class ControlTimelineTests: LoomUITestCase {
    func testParameterKeyframesReachTheControlOncePerFrameWhileRunningAndFireTheirEventsOnce() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("Reduce motion freezes the timeline") }
        let probe = AnimatedProbe()
        let source = """
        state go = false
        VStack {
            Media("diamond").frame(width: 50, height: 50)
                .keyframes(params: go ? ["width": [34, 60, 18], "speed": [0.24, 6.5, 6.5]] : nil, events: go ? [["at": 0.5, "name": "spin", "args": [7, 0.7]]] : [], times: [0, 0.5, 1], duration: 1).id("d")
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 200, height: 200), trust: .app, rendersInitially: false)
        view.media = { _, _ in probe }
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 60))
        host(view)
        clock.advance()
        XCTAssertTrue(probe.applied.isEmpty)
        view.runtime.set("go", .bool(true))
        view.updateNow()
        XCTAssertEqual(probe.applied.last?["width"] ?? -1, 34, accuracy: 1e-9)
        let first = probe.applied.count
        for _ in 0..<30 { clock.advance() }
        XCTAssertEqual(probe.applied.count - first, 30)
        XCTAssertEqual(probe.applied.last?["width"] ?? -1, 60, accuracy: 1e-6)
        XCTAssertEqual(probe.applied.last?["speed"] ?? -1, 6.5, accuracy: 1e-6)
        XCTAssertEqual(probe.events.map(\.0), ["spin"])
        XCTAssertEqual(probe.events.first?.1, [.int(7), .double(0.7)])
        for _ in 0..<45 { clock.advance() }
        XCTAssertEqual(probe.applied.last?["width"] ?? -1, 18, accuracy: 1e-6)
        let settled = probe.applied.count
        for _ in 0..<10 { clock.advance() }
        XCTAssertEqual(probe.applied.count, settled)
        XCTAssertEqual(probe.events.count, 1)
        XCTAssertNil(view.controlTimelineStop)
        let quarter = try XCTUnwrap(view.controlParameters(id: "d", elapsed: 0.25))
        XCTAssertEqual(quarter["width"] ?? -1, 47, accuracy: 1e-6)
    }

    func testReduceMotionFreezesOnTheLastValuesWithoutEventsAndARecreatedControlGetsTheCurrentValues() throws {
        hold(LoomControlTimeline.reducesMotion, { true }) { LoomControlTimeline.reducesMotion = $0 }
        var probes: [AnimatedProbe] = []
        let source = """
        state go = false
        VStack {
            Media("diamond").frame(width: 50, height: 50)
                .keyframes(params: go ? ["width": [34, 60, 18]] : nil, events: go ? [["at": 0.5, "name": "spin"]] : [], duration: 1).id("d")
        }
        """
        let view = try loomView(source, width: 200, height: 200, trust: .app)
        view.media = { _, _ in let p = AnimatedProbe(); probes.append(p); return p }
        host(view)
        view.updateNow()
        view.runtime.set("go", .bool(true))
        view.updateNow()
        let probe = try XCTUnwrap(probes.last)
        XCTAssertEqual(probe.applied.count, 1)
        XCTAssertEqual(probe.applied.last?["width"] ?? -1, 18, accuracy: 1e-9)
        XCTAssertTrue(probe.events.isEmpty)
        XCTAssertNil(view.controlTimelineStop)
        let e = try XCTUnwrap(view.element(id: "d"))
        let replacement = AnimatedProbe()
        view.syncControlTimeline(replacement, e, id: ObjectIdentifier(e))
        XCTAssertEqual(replacement.applied.last?["width"] ?? -1, 18, accuracy: 1e-9)
    }
}
