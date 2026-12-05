#if os(iOS) && (DEBUG || LOOM_BENCH)
import LoomCore
import LoomPlatform
import XCTest
@_spi(LoomBench) @testable import LoomUI

final class RunAttachmentGlideTests: XCTestCase {
    private final class Leaf: LoomNativeControl {
        let view = LoomPlatformView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private static let source = """
    state rows = []
    ScrollView {
        List(spacing: 0) {
            for row in rows key row {
                ZStack {
                    Rect().fill("#eeeeee").frame(height: 40).fillWidth()
                    if row == 3 {
                        Media("leaf").frame(height: 24)
                            .attach(id: 7, through: 9, edge: .top, idle: ["delay": 0.3])
                    }
                }.fillWidth()
            }
        }
    }.fillHeight().id("scroll")
    """

    private final class Clock {
        var time = CACurrentMediaTime()
        var work: [(Double, () -> Void)] = []
    }

    @MainActor
    private func start() throws -> (host: LoomHost, scroll: Element, layer: ScrollLayer, attachment: LoomAttachmentLayer, clock: Clock) {
        let host = try LoomHost(Self.source, trust: .app)
        let view = host.view
        view.mediaFollowsScroll = true
        view.media = { _, _ in Leaf() }
        view.runtime.set("rows", .list((0..<100).map(Value.int)))
        view.updateNow()
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(requestsMaximumRefreshRate: true) }
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let clock = Clock()
        view.attachmentClock = { clock.time }
        view.scheduleScrollCompletion = { delay, work in clock.work.append((clock.time + delay, work)) }
        view.setGlideReplayClock { clock.time }
        let speed = CGPoint(x: 0, y: -1500)
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: .zero, timestamp: clock.time, velocity: speed))
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .ended, translation: .zero, timestamp: clock.time, velocity: speed))
        return (host, scroll, layer, try XCTUnwrap(layer.attachments[.int(7)]), clock)
    }

    @MainActor
    func testPresentedFlingMatchesSolveWhileRidingParkedAndPushed() throws {
        let scene = try start()
        let view = scene.host.view
        let motion = view.layerScrollMotion
        let frameClock = view.frameClock
        frameClock?.visibilityOverride = false
        frameClock?.refresh()
        defer {
            motion.stopGlide(touching: false)
            view.setGlideReplayClock(nil)
            frameClock?.visibilityOverride = nil
            frameClock?.refresh()
        }
        let content = scene.layer.content
        var phases: Set<Int> = []
        for _ in 0..<110 {
            guard let track = scene.layer.glideTrack else { break }
            if let attachment = scene.layer.attachments[.int(7)], let solve = attachment.solve,
               let low = solve.lowBreakpoint, let high = solve.highBreakpoint {
                for index in track.times.indices.dropLast() {
                    let time = (track.times[index] + track.times[index + 1]) / 2
                    let offset = track.offset(at: time) - track.translation + track.position - content.position.y
                    let phase: Int
                    if offset < low - 1 {
                        phase = 0
                    } else if offset > high + 1 {
                        phase = 2
                    } else if offset > low + 1 && offset < high - 1 {
                        phase = 1
                    } else {
                        continue
                    }
                    guard phases.insert(phase).inserted else { continue }
                    XCTAssertNotNil(attachment.animation(forKey: LoomAttachmentLayer.positionKey))
                    try withFrozenContent(content, at: time) {
                        waitUntil {
                            guard let shown = content.presentation() else { return false }
                            return shown.speed == 0 && abs(shown.timeOffset - time) < 0.0001 &&
                                abs(-shown.position.y - offset) <= 0.5 && attachment.presentation() != nil
                        }
                        let shownOffset = -(try XCTUnwrap(content.presentation())).position.y
                        let shownY = try XCTUnwrap(attachment.presentation()).position.y
                        XCTAssertEqual(shownY, solve.y(atOffset: shownOffset), accuracy: 0.5)
                    }
                }
            }
            if phases.count == 3 { break }
            scene.clock.time += 1.0 / 120
            if !motion.tickGlide() { break }
        }
        XCTAssertEqual(phases, [0, 1, 2])
    }

    @MainActor
    private func withFrozenContent(_ content: CALayer, at time: CFTimeInterval, _ sample: () throws -> Void) rethrows {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.speed = 0
        content.timeOffset = time
        CATransaction.commit()
        CATransaction.flush()
        defer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.speed = 1
            content.timeOffset = 0
            CATransaction.commit()
        }
        try sample()
    }

    @MainActor
    func testLookaheadReissueKeepsPhase() throws {
        let scene = try start()
        let view = scene.host.view
        let start = try XCTUnwrap(scene.layer.glideTrack?.times.first)
        scene.clock.time += 0.08
        XCTAssertTrue(view.layerScrollMotion.tickGlide())
        let track = try XCTUnwrap(scene.layer.glideTrack)
        let animation = try XCTUnwrap(scene.attachment.animation(forKey: LoomAttachmentLayer.positionKey))
        let begin = scene.layer.content.convertTime(scene.attachment.convertTime(animation.beginTime, to: nil), from: nil)
        XCTAssertGreaterThanOrEqual(begin, start)
        XCTAssertEqual(begin, try XCTUnwrap(track.times.first), accuracy: 0.0001)
    }

    @MainActor
    func testCatchStopsAttachmentWithContent() throws {
        let scene = try start()
        let view = scene.host.view
        scene.clock.time += 0.05
        XCTAssertTrue(view.replayTouchScroll(in: scene.scroll, phase: .mayBegin, translation: .zero, timestamp: scene.clock.time, velocity: .zero))
        XCTAssertNil(scene.layer.glideTrack)
        XCTAssertNil(scene.attachment.animation(forKey: LoomAttachmentLayer.positionKey))
        let solve = try XCTUnwrap(scene.attachment.solve)
        XCTAssertEqual(scene.attachment.position.y, solve.y(atOffset: scene.scroll.scrollOffset.y), accuracy: 0.5)
    }

    @MainActor
    func testNativeLeafFollowsAttachmentTrack() throws {
        let scene = try start()
        let element = try XCTUnwrap(scene.attachment.element)
        let leaf = try XCTUnwrap(scene.host.view.nativeView(for: element)?.layer)
        let own = try XCTUnwrap(leaf.animation(forKey: LoomAttachmentLayer.positionKey) as? CAKeyframeAnimation)
        let wrapper = try XCTUnwrap(scene.attachment.animation(forKey: LoomAttachmentLayer.positionKey) as? CAKeyframeAnimation)
        XCTAssertEqual(own.keyTimes, wrapper.keyTimes)
        XCTAssertEqual(own.values as? [NSValue], wrapper.values as? [NSValue])
        XCTAssertEqual(leaf.convertTime(own.beginTime, to: nil), scene.attachment.convertTime(wrapper.beginTime, to: nil), accuracy: 0.0001)
    }

    @MainActor
    func testFlashingDuringFlingThenHides() throws {
        let scene = try start()
        let view = scene.host.view
        XCTAssertTrue(view.attachmentState(id: .int(7), in: scene.scroll)?.flashing == true)
        scene.clock.time += 0.08
        XCTAssertTrue(view.layerScrollMotion.tickGlide())
        view.layerScrollMotion.stopGlide(touching: true)
        scene.clock.time += 0.4
        while let index = scene.clock.work.firstIndex(where: { $0.0 <= scene.clock.time }) {
            scene.clock.work.remove(at: index).1()
        }
        XCTAssertFalse(try XCTUnwrap(view.attachmentState(id: .int(7), in: scene.scroll)).flashing)
    }
}
#endif
