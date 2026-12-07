#if os(iOS) && (DEBUG || LOOM_BENCH)
import UIKit
import XCTest
@testable import LoomCore
import LoomPlatform
@_spi(LoomBench) @testable import LoomUI

final class ScrollMediaOrderUIKitTests: XCTestCase {
    private static let origin = CGPoint(x: 19, y: 27)
    private static let halfTurn = CGAffineTransform(scaleX: -1, y: -1)

    private final class FillLeaf: LoomNativeControl {
        let view: UIView
        let inner: UIView

        @MainActor
        init(color: UIColor = .blue) {
            view = UIView()
            view.backgroundColor = color
            inner = UIView()
            inner.transform = ScrollMediaOrderUIKitTests.halfTurn
            view.addSubview(inner)
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    @MainActor
    private final class Fixture {
        let window: UIWindow
        let view: LoomView
        private(set) var scroll: Element!
        var media: [String: FillLeaf] = [:]

        init(_ source: String, lifts: Bool = true, followsRow: Bool = false, rotated: Bool = true) throws {
            let host = try LoomHost(source, size: CGSize(width: 360, height: 480), trust: .app)
            let view = host.view
            let bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
            let ancestor = UIView(frame: bounds.offsetBy(dx: ScrollMediaOrderUIKitTests.origin.x, dy: ScrollMediaOrderUIKitTests.origin.y))
            host.window.addSubview(ancestor)
            ancestor.addSubview(view)
            view.bounds = bounds
            view.center = CGPoint(x: bounds.midX, y: bounds.midY)
            if rotated {
                ancestor.transform = ScrollMediaOrderUIKitTests.halfTurn
                view.transform = ScrollMediaOrderUIKitTests.halfTurn
            }
            window = host.window
            self.view = view
            view.mediaFollowsScroll = true
            view.liftsContentOverMedia = lifts
            view.liftedContentFollowsRow = followsRow
            view.media = { [weak self] element, _ in
                let leaf = FillLeaf(color: .blue)
                self?.media[element.style.image] = leaf
                return leaf
            }
            view.updateNow()
            CATransaction.flush()
            scroll = try XCTUnwrap(view.firstScroll())
        }

        func element(_ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }
        func layer(_ id: String) throws -> CALayer { try XCTUnwrap(element(id).renderObject as? CALayer) }
        func scrollLayer() throws -> ScrollLayer { try XCTUnwrap(scroll.renderObject as? ScrollLayer) }
        func document() throws -> LoomMediaScrollContainer.Document {
            try XCTUnwrap(view.mediaContainers[ObjectIdentifier(scroll)]).document
        }

        func windowFrame(of element: Element) -> CGRect {
            view.rect(of: element).offsetBy(dx: ScrollMediaOrderUIKitTests.origin.x, dy: ScrollMediaOrderUIKitTests.origin.y)
        }

        func snapshot() -> Pixels {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
                UIColor.white.setFill()
                context.fill(window.bounds)
                window.layer.render(in: context.cgContext)
            }
            return Pixels(image.cgImage!)
        }
    }

    private static let listSource = #"""
    state rows = [1, 2, 3]
    ScrollView(anchor: .bottom) {
        List(spacing: 0) {
            for r in rows key r {
                ZStack(alignment: .bottomTrailing) {
                    Media("fill:\(r)").frame(width: 200, height: 110).id("m\(r)")
                    Rect().frame(width: 44, height: 20).fill("#ff0000").margin(6).id("badge\(r)")
                }.frame(height: 120).fillWidth().id("row\(r)")
            }
        }
    }.frame(width: 300, height: 400).id("scroll")
    """#

    private func isDescendant(_ layer: CALayer, of top: CALayer) -> Bool {
        var current: CALayer? = layer
        while let candidate = current {
            if candidate === top { return true }
            current = candidate.superlayer
        }
        return false
    }

    @MainActor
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

    @MainActor
    func testLiftingDrawsAboveHostedMediaInLazyListUnderRotatedAncestor() throws {
        let fixture = try Fixture(Self.listSource)
        let document = try fixture.document()
        let raised = try XCTUnwrap(document.raised)
        XCTAssertNil(fixture.view.raisedView)
        for r in 1...3 {
            let fill = try XCTUnwrap(fixture.media["fill:\(r)"]?.view)
            XCTAssertTrue(fill.superview === document)
            let fillIndex = try XCTUnwrap(document.subviews.firstIndex(of: fill))
            let raisedIndex = try XCTUnwrap(document.subviews.firstIndex(of: raised))
            XCTAssertLessThan(fillIndex, raisedIndex)
            let badgeLayer = try fixture.layer("badge\(r)")
            XCTAssertTrue(isDescendant(badgeLayer, of: raised.content))
            let badgeElement = try fixture.element("badge\(r)")
            assertFrame(badgeLayer.convert(badgeLayer.bounds, to: fixture.window.layer), fixture.windowFrame(of: badgeElement))
        }
        let pixels = fixture.snapshot()
        let badge3 = fixture.windowFrame(of: try fixture.element("badge3"))
        let fill3 = fixture.windowFrame(of: try fixture.element("m3"))
        XCTAssertEqual(pixels.color(x: Int(badge3.midX), y: Int(badge3.midY)), .red)
        XCTAssertEqual(pixels.color(x: Int(fill3.minX + 10), y: Int(fill3.minY + 10)), .blue)
    }

    @MainActor
    func testHitTestingRoutesLiftedBadgeToLoomAndUncoveredMediaToNativeUnderRotatedAncestor() throws {
        let fixture = try Fixture(Self.listSource)
        let badge = fixture.windowFrame(of: try fixture.element("badge3"))
        let fillView = try XCTUnwrap(fixture.media["fill:3"]?.view)
        let fill = fillView.convert(fillView.bounds, to: fixture.window)
        XCTAssertTrue(fixture.window.hitTest(CGPoint(x: badge.midX, y: badge.midY), with: nil) === fixture.view)
        XCTAssertTrue(fixture.window.hitTest(CGPoint(x: fill.minX + 10, y: fill.minY + 10), with: nil) === fillView)
    }

    @MainActor
    func testLiftedContentFollowsScrollAndGlideUnderRotatedAncestor() throws {
        let fixture = try Fixture(Self.listSource)
        fixture.view.runtime.set("rows", .list((1...20).map(Value.int)))
        fixture.view.updateNow()
        fixture.view.scroll(fixture.scroll, toOffset: 240, animated: false)
        let badgeLayer = try fixture.layer("badge4")
        let fillView = try XCTUnwrap(fixture.media["fill:4"]?.view)
        let beforeBadge = badgeLayer.convert(badgeLayer.bounds, to: fixture.window.layer)
        let beforeFill = fillView.convert(fillView.bounds, to: fixture.window)
        let expectedOffsetX = beforeBadge.minX - beforeFill.minX
        let expectedOffsetY = beforeBadge.minY - beforeFill.minY

        let release = CACurrentMediaTime()
        fixture.view.setGlideReplayClock { release }
        defer { fixture.view.setGlideReplayClock(nil) }
        fixture.view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        let travel = CGPoint(x: 0, y: -24)
        let velocity = CGPoint(x: 0, y: -700)
        XCTAssertTrue(fixture.view.replayTouchScroll(in: fixture.scroll, phase: .began, translation: travel, timestamp: release, velocity: velocity))
        XCTAssertTrue(fixture.view.replayTouchScroll(in: fixture.scroll, phase: .ended, translation: travel, timestamp: release, velocity: velocity))
        let scrollLayer = try fixture.scrollLayer()
        let mirror = try XCTUnwrap(scrollLayer.mirror)
        let sample = release + 0.1
        try withFrozenLayers([scrollLayer.content, mirror], at: sample) {
            waitUntil { presentedFrame(badgeLayer, in: fixture.window) != nil && presentedFrame(fillView.layer, in: fixture.window) != nil }
            let shownBadge = try XCTUnwrap(presentedFrame(badgeLayer, in: fixture.window))
            let shownFill = try XCTUnwrap(presentedFrame(fillView.layer, in: fixture.window))
            XCTAssertEqual(shownBadge.minX - shownFill.minX, expectedOffsetX, accuracy: 0.5)
            XCTAssertEqual(shownBadge.minY - shownFill.minY, expectedOffsetY, accuracy: 0.5)
        }
    }

    @MainActor
    func testRowsScrolledAwayDropAnchorsAndReturnUnderRotatedAncestor() throws {
        let fixture = try Fixture(Self.listSource)
        fixture.view.runtime.set("rows", .list((1...30).map(Value.int)))
        fixture.view.updateNow()
        CATransaction.flush()
        let bottomVisible = Set(fixture.view.renderer.scrollRaised.values.compactMap { $0.element?.style.id })
        XCTAssertFalse(bottomVisible.isEmpty)

        fixture.view.scroll(fixture.scroll, toOffset: 0, animated: false)
        fixture.view.updateNow()
        CATransaction.flush()
        let topVisible = Set(fixture.view.renderer.scrollRaised.values.compactMap { $0.element?.style.id })
        XCTAssertFalse(topVisible.isEmpty)
        XCTAssertTrue(topVisible.isDisjoint(with: bottomVisible))
        let raised = try XCTUnwrap(try fixture.document().raised)
        XCTAssertEqual(raised.content.sublayers?.count, fixture.view.renderer.scrollRaised.count)

        fixture.view.scroll(fixture.scroll, toOffset: fixture.scroll.maxScrollOffset, animated: false)
        fixture.view.updateNow()
        CATransaction.flush()
        XCTAssertEqual(Set(fixture.view.renderer.scrollRaised.values.compactMap { $0.element?.style.id }), bottomVisible)
    }

    @MainActor
    func testLiftingUnchangedByDefaultOnUIKit() throws {
        for modifier in [".pressScale(0.95)", ".opacity(0.5)", ".scale(0.9)"] {
            let source = #"""
            state rows = [1, 2]
            ScrollView {
                List(spacing: 0) {
                    for r in rows key r {
                        ZStack(alignment: .bottomTrailing) {
                            Media("fill:\(r)").frame(width: 200, height: 100)
                            Rect().frame(width: 40, height: 18).fill("#ff0000").id("badge\(r)")
                        }\#(modifier).frame(height: 110).fillWidth()
                    }
                }
            }.frame(width: 300, height: 400).id("scroll")
            """#
            let fixture = try Fixture(source, lifts: true, followsRow: false)
            XCTAssertFalse(fixture.view.liftedContentFollowsRow)
            let content = try fixture.scrollLayer().content
            for r in 1...2 {
                XCTAssertTrue(isDescendant(try fixture.layer("badge\(r)"), of: content), modifier)
            }
            XCTAssertTrue(fixture.view.renderer.scrollRaised.isEmpty, modifier)
        }
    }
}
#endif
