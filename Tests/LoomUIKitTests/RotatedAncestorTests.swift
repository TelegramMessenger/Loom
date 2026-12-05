#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
import XCTest
import LoomCore
import LoomPlatform
@_spi(LoomBench) @testable import LoomUI

final class RotatedAncestorTests: XCTestCase {
    private static let document = """
    state tapped = ""
    state leafHeight = 48
    ScrollView {
        VStack(spacing: 0) {
            Rect().frame(width: 84, height: 48).fill("#ff0000").id("earlier")
                .accessibilityLabel("Earlier").onTap { tapped = "earlier" }
                .onMenu { emit("open") }
            Rect().frame(width: 108, height: 62).fill("#0000ff").id("later")
                .accessibilityLabel("Later").onTap { tapped = "later" }
            VStack(spacing: 0) {
                Media("leaf").frame(width: 96, height: leafHeight).id("leaf")
            }.background("#dddddd").pressScale(0.9).onTap {}.id("surface")
            Rect().frame(width: 210, height: 1500)
        }
    }.frame(width: 260, height: 300).id("scroll")
    """

    @MainActor
    func testTapHitsElementUnderFingerInScreenSpace() async throws {
        let fixture = try Fixture()
        fixture.view.touchPressDelay = 0
        for id in ["earlier", "later"] {
            let row = try fixture.element(id)
            let touch = WindowContact(point: fixture.centerInWindow(row))
            fixture.view.beginTouchContact(touch)
            XCTAssertTrue(fixture.view.pressed === row)
            fixture.view.endTouchContact(touch)
            fixture.view.updateNow()
            XCTAssertEqual(fixture.view.runtime.value(of: "tapped")?.asString, id)
        }
    }

    func testPanDownRevealsEarlierContent() throws {
        let fixture = try Fixture()
        let view = fixture.view
        let scroll = fixture.scroll
        view.scroll(scroll, toOffset: 60, animated: false)
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(usesRecognizerRelativeTranslation: true) }
        let earlier = try fixture.element("earlier")
        let layer = try XCTUnwrap(earlier.renderObject as? CALayer)
        let viewport = fixture.windowFrame(of: scroll)
        let before = layer.convert(layer.bounds, to: fixture.window.layer)
        XCTAssertLessThan(before.maxY, viewport.minY)

        let origin = CGPoint(x: viewport.midX, y: viewport.midY)
        let pan = WindowPan()
        view.addGestureRecognizer(pan)
        defer { view.removeGestureRecognizer(pan) }
        pan.point = CGPoint(x: origin.x, y: origin.y + 14)
        pan.delta.y = 14
        pan.state = .began
        view.panned(pan)
        pan.point.y += 26
        pan.delta.y = 26
        pan.state = .changed
        view.panned(pan)
        let after = layer.convert(layer.bounds, to: fixture.window.layer)
        XCTAssertEqual(scroll.scrollOffset.y, 20, accuracy: 0.5)
        assertFrame(after, before.offsetBy(dx: 0, dy: 40))
        XCTAssertGreaterThan(after.maxY, viewport.minY)
        pan.delta = .zero
        pan.state = .cancelled
        view.panned(pan)
    }

    func testGlideKeyframesSignAndPresentedOffset() throws {
        let fixture = try Fixture()
        let layer = try fixture.scrollLayer()
        let content = layer.content
        let release = startGlide(fixture)
        defer { fixture.view.setGlideReplayClock(nil) }
        let issued = try XCTUnwrap(content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation)
        let values = try XCTUnwrap(issued.values as? [NSValue]).map(\.cgPointValue)
        XCTAssertTrue(issued.isAdditive)
        XCTAssertEqual(issued.keyPath, "position")
        XCTAssertTrue(values.allSatisfy { $0.x == 0 })
        XCTAssertLessThan(try XCTUnwrap(values.last).y, try XCTUnwrap(values.first).y)

        let sample = release + 0.12
        let track = try XCTUnwrap(layer.glideTrack)
        let expected = track.offset(at: content.convertTime(sample, from: nil)) + track.position - content.position.y
        XCTAssertGreaterThan(expected, fixture.scroll.scrollOffset.y + 10)
        let row = try fixture.element("surface")
        let rowLayer = try XCTUnwrap(row.renderObject as? CALayer)
        let expectedFrame = fixture.windowFrame(of: row).offsetBy(dx: 0, dy: fixture.scroll.scrollOffset.y - expected)
        try withFrozenLayers([content], at: sample) {
            waitUntil { abs(fixture.view.visualScrollOffset(of: fixture.scroll).y - expected) < 0.5 }
            assertFrame(try XCTUnwrap(presentedFrame(rowLayer, in: fixture.window)), expectedFrame)
        }
    }

    @MainActor
    func testCatchUsesScreenPoint() async throws {
        let fixture = try Fixture()
        let view = fixture.view
        let release = startGlide(fixture)
        let viewport = fixture.windowFrame(of: fixture.scroll)
        let finger = CGPoint(x: viewport.minX + 67, y: viewport.maxY - 9)
        let local = CGPoint(x: finger.x - Fixture.origin.x, y: finger.y - Fixture.origin.y)
        let touch = WindowContact(point: finger, timestamp: release + 0.12)
        var catches: [CGPoint] = []
        view.onTouchCatch = { catches.append($0) }
        let layer = try fixture.scrollLayer()
        let content = layer.content
        defer { view.setGlideReplayClock(nil) }

        withFrozenLayers([content], at: touch.timestamp) {
            let model = fixture.scroll.scrollOffset.y
            waitUntil { view.visualScrollOffset(of: fixture.scroll).y > model + 10 }
            let shown = view.visualScrollOffset(of: fixture.scroll).y
            XCTAssertNil(view.scrollForTouchDownCatch(at: finger))
            XCTAssertTrue(view.scrollForTouchDownCatch(at: touch.location(in: view)) === fixture.scroll)
            view.setGlideReplayClock(nil)
            view.scrollPan.noteTouchDown(touch)
            view.beginTouchContact(touch)

            XCTAssertTrue(view.lastTouchCaughtMovingContent)
            XCTAssertNil(view.pressed)
            XCTAssertNil(view.heldPress)
            XCTAssertNil(layer.glideTrack)
            XCTAssertEqual(fixture.scroll.scrollOffset.y, shown, accuracy: 0.5)
        }
        view.scrollPan.noteTouchUp(touch, scrolled: false)
        view.endTouchContact(touch)
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        XCTAssertEqual(catches.count, 1)
        let caught = try XCTUnwrap(catches.first)
        XCTAssertEqual(caught.x, local.x, accuracy: 0.001)
        XCTAssertEqual(caught.y, local.y, accuracy: 0.001)
        XCTAssertEqual(view.runtime.value(of: "tapped")?.asString, "")
    }

    func testHostedLeafWindowFrameEqualsElementFrame() throws {
        let fixture = try Fixture()
        let view = fixture.view
        let scroll = fixture.scroll
        let leaf = fixture.hostLeaf()
        let element = try fixture.element("leaf")
        XCTAssertTrue(view.nativeView(for: element) === leaf.view)
        assertFrame(leaf.view.convert(leaf.view.bounds, to: fixture.window), fixture.windowFrame(of: element))

        let release = CACurrentMediaTime()
        view.setGlideReplayClock { release }
        defer { view.setGlideReplayClock(nil) }
        let travel = CGPoint(x: 0, y: -28)
        let velocity = CGPoint(x: 0, y: -600)
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: travel, timestamp: release, velocity: velocity))
        XCTAssertEqual(scroll.scrollOffset.y, 18, accuracy: 0.5)
        assertFrame(leaf.view.convert(leaf.view.bounds, to: fixture.window), fixture.windowFrame(of: element))
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .ended, translation: travel, timestamp: release, velocity: velocity))
        let layer = try fixture.scrollLayer()
        let document = try XCTUnwrap(layer.mirrorDocument)
        XCTAssertTrue(leaf.view.superview === document)
        let mirror = document.layer
        XCTAssertNotNil(mirror.animation(forKey: LoomView.glideAnimationKey))
        let sample = release + 0.12
        let modelFrame = fixture.windowFrame(of: element)
        let modelOffset = scroll.scrollOffset.y
        try withFrozenLayers([layer.content, mirror], at: sample) {
            waitUntil { view.visualScrollOffset(of: scroll).y > modelOffset + 10 }
            let shown = view.visualScrollOffset(of: scroll).y
            let expected = modelFrame.offsetBy(dx: 0, dy: modelOffset - shown)
            waitUntil {
                guard let frame = presentedFrame(leaf.view.layer, in: fixture.window) else { return false }
                return abs(frame.minY - expected.minY) < 0.5
            }
            assertFrame(try XCTUnwrap(presentedFrame(leaf.view.layer, in: fixture.window)), expected)
        }

        view.scroll(scroll, toOffset: 24, animated: false)
        let before = leaf.view.bounds.height
        view.runtime.animateNextFlush(0.5)
        view.runtime.set("leafHeight", .int(68))
        view.updateNow()
        XCTAssertEqual(before, 48, accuracy: 0.5)
        XCTAssertEqual(leaf.view.bounds.height, 68, accuracy: 0.5)
        let size = try XCTUnwrap(leaf.view.layer.animation(forKey: "bounds.size") as? CABasicAnimation)
        XCTAssertEqual((size.fromValue as? NSValue)?.cgSizeValue.height, before)
        XCTAssertEqual((size.toValue as? NSValue)?.cgSizeValue.height, 68)
        assertFrame(leaf.view.convert(leaf.view.bounds, to: fixture.window), fixture.windowFrame(of: element))
    }

    @MainActor
    func testPressMotionNeverClobbersInnerTransform() async throws {
        let fixture = try Fixture()
        let leaf = fixture.hostLeaf()
        let surface = try fixture.element("surface")
        let layer = try XCTUnwrap(surface.renderObject as? CALayer)
        let touch = WindowContact(point: fixture.centerInWindow(surface))
        fixture.view.touchPressDelay = 0
        fixture.view.beginTouchContact(touch)
        XCTAssertTrue(fixture.view.pressed === surface)
        let down = try XCTUnwrap(layer.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)
        XCTAssertEqual((down.toValue as? NSNumber)?.doubleValue, 0.9)
        XCTAssertEqual(leaf.inner.transform, Fixture.halfTurn)
        XCTAssertTrue(leaf.inner.layer.animationKeys()?.isEmpty ?? true)
        XCTAssertTrue(leaf.view.transform.isIdentity)

        fixture.view.endTouchContact(touch)
        let up = try XCTUnwrap(layer.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)
        XCTAssertEqual((up.toValue as? NSNumber)?.doubleValue, 1)
        XCTAssertEqual(leaf.inner.transform, Fixture.halfTurn)
        XCTAssertTrue(leaf.inner.layer.animationKeys()?.isEmpty ?? true)
        XCTAssertTrue(leaf.view.transform.isIdentity)
    }

    func testAttachmentWindowFrameParksAtScreenEdge() throws {
        let fixture = try Fixture("""
        state rows = [0, 1, 2, 3, 4, 5, 6, 7]
        ZStack(alignment: .topLeading) {
            ScrollView {
                List(spacing: 0) {
                    for row in rows key row {
                        VStack(spacing: 0) {
                            if row == 0 {
                                Media("leaf").frame(width: 96, height: 34).id("leaf")
                                    .attach(id: "band", through: 5, edge: .top, floating: true)
                            }
                            Rect().fill("#dddddd").frame(width: 260, height: 56)
                        }
                    }
                }
            }.frame(width: 260, height: 300).contentInsets(top: 17).id("scroll")
        }
        """)
        let leaf = fixture.hostLeaf()
        let attachment = try fixture.element("leaf")
        XCTAssertTrue(fixture.view.nativeView(for: attachment) === leaf.view)
        let viewport = fixture.windowFrame(of: fixture.scroll)
        XCTAssertEqual(viewport.height, 300, accuracy: 0.5)
        XCTAssertEqual(fixture.scroll.maxScrollOffset, 165, accuracy: 0.5)
        for offset in [CGFloat(72), 120] {
            fixture.view.scroll(fixture.scroll, toOffset: offset, animated: false)
            XCTAssertEqual(fixture.scroll.scrollOffset.y, offset, accuracy: 0.5)
            XCTAssertEqual(fixture.view.attachmentState(id: .string("band"), in: fixture.scroll)?.parked, true)
            let frame = leaf.view.convert(leaf.view.bounds, to: fixture.window)
            XCTAssertEqual(frame.minY, viewport.minY + 17, accuracy: 0.5)
            XCTAssertEqual(frame.height, 34, accuracy: 0.5)
            assertFrame(frame, fixture.windowFrame(of: attachment))
            XCTAssertEqual(leaf.inner.transform, Fixture.halfTurn)
        }
    }

    func testMenuSourceRectInWindowSpace() throws {
        let fixture = try Fixture()
        let root = UIViewController()
        let ancestor = try XCTUnwrap(fixture.view.superview)
        fixture.window.rootViewController = root
        root.view.addSubview(ancestor)
        fixture.window.makeKeyAndVisible()
        defer { fixture.window.isHidden = true }
        let row = try fixture.element("earlier")
        let expected = fixture.centerInWindow(row)
        var event: LoomInputEvent?
        fixture.view.onEmit = { [weak view = fixture.view] name, _ in
            if name == "open" { event = view?.menuEvent }
        }
        XCTAssertTrue(fixture.view.openMenuForAccessibility(row))
        let point = try XCTUnwrap(event).locationInWindow
        assertFrame(CGRect(origin: point, size: .zero), CGRect(origin: expected, size: .zero))

        let local = fixture.view.convert(point, from: nil)
        let presenter = LoomMenuPresenter(entries: [LoomMenuEntry(title: "Open")])
        defer { presenter.close() }
        presenter.showSheet(from: fixture.view, at: local)
        let sheet = try XCTUnwrap(root.presentedViewController as? UIAlertController)
        if let popover = sheet.popoverPresentationController {
            let source = try XCTUnwrap(popover.sourceView)
            XCTAssertTrue(source === fixture.view)
            assertFrame(source.convert(popover.sourceRect, to: fixture.window), CGRect(origin: expected, size: .zero))
        } else {
            XCTAssertEqual(local.x, fixture.view.rect(of: row).midX, accuracy: 0.001)
            XCTAssertEqual(local.y, fixture.view.rect(of: row).midY, accuracy: 0.001)
        }
    }

    func testAccessibilityFramesInViewSpace() throws {
        let fixture = try Fixture()
        fixture.view.scroll(fixture.scroll, toOffset: 12, animated: false)
        let window = fixture.window
        let container = try XCTUnwrap(fixture.view.accessibilityElements?.first as? LoomAccessibilityElement)
        let children = try XCTUnwrap(container.accessibilityElements).compactMap { $0 as? LoomAccessibilityElement }
        for id in ["earlier", "later"] {
            let row = try fixture.element(id)
            let node = try XCTUnwrap(children.first { $0.accessibilityLabel == id.capitalized })
            XCTAssertFalse(node.accessibilityFrame.isEmpty)
            let inWindow = window.convert(node.accessibilityFrame, from: window.screen.coordinateSpace)
            let inView = inWindow.offsetBy(dx: -Fixture.origin.x, dy: -Fixture.origin.y)
            assertFrame(inView, fixture.view.absoluteFrame(row).intersection(fixture.view.bounds))
        }
    }

    func testDefaultRenderingMatchesUnrotatedHost() throws {
        let plain = try Fixture(rotated: false)
        let rotated = try Fixture()
        XCTAssertNil(plain.view.touchScrollConfiguration)
        XCTAssertNil(rotated.view.touchScrollConfiguration)
        XCTAssertEqual(plain.scroll.scrollOffset, .zero)
        XCTAssertEqual(rotated.scroll.scrollOffset, .zero)
        let plainImage = plain.snapshot()
        let rotatedImage = rotated.snapshot()
        let earlier = plain.centerInWindow(try plain.element("earlier"))
        let pixels = Pixels(try XCTUnwrap(plainImage.cgImage))
        XCTAssertEqual(pixels.color(x: Int(earlier.x), y: Int(earlier.y)), .red)
        XCTAssertEqual(try XCTUnwrap(plainImage.pngData()), try XCTUnwrap(rotatedImage.pngData()))
    }

    private func startGlide(_ fixture: Fixture) -> CFTimeInterval {
        let view = fixture.view
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        view.scroll(fixture.scroll, toOffset: 40, animated: false)
        let release = CACurrentMediaTime()
        view.setGlideReplayClock { release }
        let travel = CGPoint(x: 0, y: -24)
        let velocity = CGPoint(x: 0, y: -850)
        for phase in [LoomInputEvent.Phase.began, .ended] {
            XCTAssertTrue(view.replayTouchScroll(in: fixture.scroll, phase: phase, translation: travel, timestamp: release, velocity: velocity))
        }
        return release
    }

    private func withFrozenLayers(_ layers: [CALayer], at time: CFTimeInterval, _ body: () throws -> Void) rethrows {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in layers {
            let localTime = layer.convertTime(time, from: nil)
            layer.speed = 0
            layer.timeOffset = localTime
        }
        CATransaction.commit()
        CATransaction.flush()
        defer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in layers {
                layer.speed = 1
                layer.timeOffset = 0
            }
            CATransaction.commit()
        }
        try body()
    }

    private func presentedFrame(_ layer: CALayer, in window: UIWindow) -> CGRect? {
        guard let shown = layer.presentation(), let target = window.layer.presentation() else { return nil }
        return shown.convert(shown.bounds, to: target)
    }

    private func assertFrame(_ actual: CGRect, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 0.5, file: file, line: line)
    }

    private struct Fixture {
        static let origin = CGPoint(x: 19, y: 27)
        static let halfTurn = CGAffineTransform(scaleX: -1, y: -1)

        let window: UIWindow
        let view: LoomView
        let scroll: Element

        init(_ source: String = RotatedAncestorTests.document, rotated: Bool = true) throws {
            let host = try LoomHost(source, size: CGSize(width: 360, height: 480), trust: .app)
            let view = host.view
            let bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
            let ancestor = UIView(frame: bounds.offsetBy(dx: Self.origin.x, dy: Self.origin.y))
            host.window.addSubview(ancestor)
            ancestor.addSubview(view)
            view.bounds = bounds
            view.center = CGPoint(x: bounds.midX, y: bounds.midY)
            if rotated {
                ancestor.transform = Self.halfTurn
                view.transform = Self.halfTurn
            }
            view.updateNow()
            window = host.window
            self.view = view
            scroll = try XCTUnwrap(view.element(id: "scroll"))
        }

        func element(_ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }

        func scrollLayer() throws -> ScrollLayer { try XCTUnwrap(scroll.renderObject as? ScrollLayer) }

        func windowFrame(of element: Element) -> CGRect {
            view.rect(of: element).offsetBy(dx: Self.origin.x, dy: Self.origin.y)
        }

        func centerInWindow(_ element: Element) -> CGPoint {
            let rect = windowFrame(of: element)
            return CGPoint(x: rect.midX, y: rect.midY)
        }

        func hostLeaf() -> Leaf {
            let leaf = Leaf()
            view.mediaFollowsScroll = true
            view.media = { _, _ in leaf }
            view.updateNow()
            return leaf
        }

        func snapshot() -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
                UIColor.white.setFill()
                context.fill(window.bounds)
                window.layer.render(in: context.cgContext)
            }
        }
    }

    private final class Leaf: LoomNativeControl {
        let view = UIView()
        let inner = UIView()
        var followsAncestorMotion: Bool { true }

        init() {
            inner.bounds = CGRect(x: 0, y: 0, width: 20, height: 18)
            inner.center = CGPoint(x: 14, y: 12)
            inner.transform = Fixture.halfTurn
            view.addSubview(inner)
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private final class WindowContact: LoomTouchContact {
        let point: CGPoint
        let timestamp: TimeInterval
        let tapCount = 1
        let type = UITouch.TouchType.direct

        init(point: CGPoint, timestamp: TimeInterval = CACurrentMediaTime()) {
            self.point = point
            self.timestamp = timestamp
        }

        func location(in view: UIView?) -> CGPoint { view?.convert(point, from: nil) ?? point }
    }

    private final class WindowPan: UIPanGestureRecognizer {
        var point = CGPoint.zero
        var delta = CGPoint.zero
        private var scripted = UIGestureRecognizer.State.possible

        override var state: UIGestureRecognizer.State {
            get { scripted }
            set { scripted = newValue }
        }

        override func location(in view: UIView?) -> CGPoint { view?.convert(point, from: nil) ?? point }

        override func translation(in view: UIView?) -> CGPoint {
            guard let view else { return delta }
            let base = view.convert(CGPoint.zero, from: nil)
            let endpoint = view.convert(delta, from: nil)
            return CGPoint(x: endpoint.x - base.x, y: endpoint.y - base.y)
        }
    }
}
#endif
