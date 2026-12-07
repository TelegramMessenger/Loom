#if os(iOS) && (DEBUG || LOOM_BENCH)
import UIKit
import XCTest
@testable import LoomCore
import LoomPlatform
@_spi(LoomBench) @testable import LoomUI

final class LiftedPlaneFollowTests: XCTestCase {
    private static let origin = CGPoint(x: 19, y: 27)
    private static let halfTurn = CGAffineTransform(scaleX: -1, y: -1)
    private static let linearCurve = LoomCurve.timed(.named("linear"), duration: 1, delay: 0)

    private final class FillLeaf: LoomNativeControl {
        let view: UIView
        let inner: UIView
        var followsAncestorOpacity: Bool { true }
        var followsAncestorMotion: Bool { true }

        @MainActor
        init(color: UIColor = .blue) {
            view = UIView()
            view.backgroundColor = color
            inner = UIView()
            inner.transform = LiftedPlaneFollowTests.halfTurn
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

    private final class Clock {
        var time = 100.0
        var work: [(Double, () -> Void)] = []

        func install(on view: LoomView) {
            view.attachmentClock = { self.time }
            view.scheduleScrollCompletion = { delay, run in self.work.append((self.time + delay, run)) }
        }

        func advance(_ interval: Double) {
            let target = time + interval
            while let index = work.indices.min(by: { work[$0].0 < work[$1].0 }), work[index].0 <= target {
                let next = work.remove(at: index)
                time = next.0
                next.1()
            }
            time = target
        }
    }

    @MainActor
    private final class Fixture {
        let window: UIWindow
        let view: LoomView
        private(set) var scroll: Element!
        var media: [String: FillLeaf] = [:]

        init(_ source: String, lifts: Bool = true, followsRow: Bool = true,
             colorForName: @escaping (String) -> UIColor = { _ in .blue }) throws {
            let host = try LoomHost(source, size: CGSize(width: 360, height: 480), trust: .app)
            let view = host.view
            let bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
            let ancestor = UIView(frame: bounds.offsetBy(dx: LiftedPlaneFollowTests.origin.x, dy: LiftedPlaneFollowTests.origin.y))
            host.window.addSubview(ancestor)
            ancestor.addSubview(view)
            view.bounds = bounds
            view.center = CGPoint(x: bounds.midX, y: bounds.midY)
            ancestor.transform = LiftedPlaneFollowTests.halfTurn
            view.transform = LiftedPlaneFollowTests.halfTurn
            window = host.window
            self.view = view
            view.mediaFollowsScroll = true
            view.liftsContentOverMedia = lifts
            view.liftedContentFollowsRow = followsRow
            view.media = { [weak self] element, _ in
                let leaf = FillLeaf(color: colorForName(element.style.image))
                self?.media[element.style.image] = leaf
                return leaf
            }
            view.updateNow()
            CATransaction.flush()
            scroll = try XCTUnwrap(view.firstScroll())
        }

        func element(_ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }
        func layer(_ id: String) throws -> CALayer { try XCTUnwrap(element(id).renderObject as? CALayer) }
        func anchor(_ id: String) throws -> LoomRaisedAnchor {
            try XCTUnwrap(view.renderer.scrollRaised[ObjectIdentifier(try element(id))])
        }
        func document() throws -> LoomMediaScrollContainer.Document {
            try XCTUnwrap(view.mediaContainers[ObjectIdentifier(scroll)]).document
        }

        func windowFrame(of element: Element) -> CGRect {
            view.rect(of: element).offsetBy(dx: LiftedPlaneFollowTests.origin.x, dy: LiftedPlaneFollowTests.origin.y)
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

    @MainActor
    private func presentedFrame(_ layer: CALayer, in window: UIWindow) -> CGRect? {
        guard let shown = layer.presentation(), let target = window.layer.presentation() else { return nil }
        return shown.convert(shown.bounds, to: target)
    }

    @MainActor
    private func effectivePresentedOpacity(_ layer: CALayer, in window: UIWindow) -> Float? {
        guard var current = layer.presentation(), let root = window.layer.presentation() else { return nil }
        var product: Float = 1
        while current !== root {
            product *= current.opacity
            guard let parent = current.superlayer else { return nil }
            current = parent
        }
        return product
    }

    private func assertFrame(_ actual: CGRect, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 0.5, file: file, line: line)
    }

    @MainActor
    private func withFrozenWindow(_ window: UIWindow, at start: CFTimeInterval, _ body: (CFTimeInterval) throws -> Void) throws {
        let root = window.layer
        let localStart = root.convertTime(start, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.speed = 0
        root.timeOffset = localStart
        CATransaction.commit()
        CATransaction.flush()
        defer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.speed = 1
            root.timeOffset = 0
            CATransaction.commit()
        }
        try body(localStart)
    }

    @MainActor
    private func seek(_ window: UIWindow, to localTime: CFTimeInterval) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.layer.timeOffset = localTime
        CATransaction.commit()
        CATransaction.flush()
    }

    @MainActor
    func testLiftingUnchangedByDefault() throws {
        let source = #"""
        state rows = [1, 2]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 90)
                        Rect().frame(width: 50, height: 22).fill("#ff0000").id("badge\(r)")
                    }.opacity(0.6).frame(width: 200, height: 90).id("row\(r)")
                }
            }
        }.frame(width: 300, height: 400).id("scroll")
        """#
        let blocked = try Fixture(source, lifts: true, followsRow: false)
        XCTAssertFalse(blocked.view.liftedContentFollowsRow)
        XCTAssertTrue(blocked.view.renderer.scrollRaised.isEmpty)
        XCTAssertTrue(blocked.view.renderer.overMedia.isEmpty)

        let fixture = try Fixture(#"""
        state rows = [1, 2]
        state dy = 0.0
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 90)
                        Rect().frame(width: 50, height: 22).fill("#ff0000").id("badge\(r)")
                    }.offset(y: dy).frame(width: 200, height: 90).id("row\(r)")
                }
            }
        }.frame(width: 300, height: 400).id("scroll")
        """#, lifts: true, followsRow: false)
        XCTAssertFalse(LoomLiftTracking.tracks(fixture.view.renderer.followHub))
        let a = try fixture.anchor("badge1")
        XCTAssertFalse(a.followsRow)
        XCTAssertFalse(a.isAttachment)
        XCTAssertNil(a.content)
        XCTAssertNil(a.attachmentProxy)
        XCTAssertTrue(a.hostLayer === a.layer)
        XCTAssertTrue(a.layer is LoomScrollRaisedLayer)
        XCTAssertTrue(a.layer.masksToBounds)
        XCTAssertTrue(CATransform3DIsIdentity(a.layer.transform))
        var badgeAncestor: CALayer? = try fixture.layer("badge1")
        while let current = badgeAncestor, current !== a.layer { badgeAncestor = current.superlayer }
        XCTAssertTrue(badgeAncestor === a.layer)
        let document = try fixture.document()
        XCTAssertFalse(document.followsRowOrder)
        XCTAssertNil(document.attachmentRaised)
        let raised = try XCTUnwrap(document.raised)
        XCTAssertTrue(a.layer.superlayer === raised.content)
        XCTAssertTrue(raised.subviews.isEmpty)
        let fill = try XCTUnwrap(fixture.media["fill:1"]?.view)
        let fillIndex = try XCTUnwrap(document.subviews.firstIndex(of: fill))
        let raisedIndex = try XCTUnwrap(document.subviews.firstIndex(of: raised))
        XCTAssertLessThan(fillIndex, raisedIndex)

        fixture.view.runtime.animateNextFlush(0.5)
        fixture.view.runtime.set("dy", .double(10))
        fixture.view.updateNow()
        var stamped = 0
        func visit(_ layer: CALayer) {
            if let loom = layer as? LoomLayer, loom.liftStamps != nil { stamped += 1 }
            for child in layer.sublayers ?? [] { visit(child) }
        }
        visit(fixture.view.layer)
        XCTAssertEqual(stamped, 0)
        XCTAssertTrue(a.layer.animationKeys()?.contains { $0.hasPrefix(LoomRaisedFollow.keyPrefix) } != true)
    }

    @MainActor
    func testLiftedContentFollowsRowOpacityPerFrameUnderRotation() throws {
        let fixture = try Fixture(#"""
        state rows = [1]
        state alpha = 1.0
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 90).id("m\(r)")
                        Rect().frame(width: 50, height: 24).fill("#ff0000").offset(x: 20, y: 20).id("badge\(r)")
                    }.opacity(alpha).frame(width: 200, height: 90).id("row\(r)")
                }
            }
        }.frame(width: 300, height: 400).id("scroll")
        """#)
        let rowLayer = try fixture.layer("row1")
        let badgeLayer = try fixture.layer("badge1")
        let fillLayer = try XCTUnwrap(fixture.media["fill:1"]?.view.layer)
        let start = CACurrentMediaTime()
        try withFrozenWindow(fixture.window, at: start) { localStart in
            fixture.view.runtime.animateNextFlush(1, curve: Self.linearCurve)
            fixture.view.runtime.set("alpha", .double(0.2))
            fixture.view.updateNow()
            CATransaction.flush()
            for progress in [0.0, 0.25, 0.5, 0.75, 1.0] {
                seek(fixture.window, to: localStart + progress)
                let expected = Float(1.0 - 0.8 * progress)
                waitUntil {
                    guard let rowAlpha = self.effectivePresentedOpacity(rowLayer, in: fixture.window),
                          let badgeAlpha = self.effectivePresentedOpacity(badgeLayer, in: fixture.window) else { return false }
                    return abs(rowAlpha - expected) <= 0.03 && abs(badgeAlpha - expected) <= 0.03
                }
                let rowAlpha = try XCTUnwrap(effectivePresentedOpacity(rowLayer, in: fixture.window))
                let badgeAlpha = try XCTUnwrap(effectivePresentedOpacity(badgeLayer, in: fixture.window))
                let fillAlpha = try XCTUnwrap(effectivePresentedOpacity(fillLayer, in: fixture.window))
                XCTAssertEqual(badgeAlpha, rowAlpha, accuracy: 0.02)
                XCTAssertEqual(badgeAlpha, fillAlpha, accuracy: 0.02)
            }
        }
        let raised = try XCTUnwrap(try fixture.document().raised)
        let badgeRect = fixture.windowFrame(of: try fixture.element("badge1"))
        let badgePoint = CGPoint(x: badgeRect.midX, y: badgeRect.midY)
        XCTAssertTrue(raised.hitTest(raised.convert(badgePoint, from: fixture.window), with: nil) === fixture.view)
        fixture.view.runtime.set("alpha", .double(0))
        fixture.view.updateNow()
        XCTAssertEqual(try fixture.anchor("badge1").layer.opacity, 0, accuracy: 0.001)
        XCTAssertNil(raised.hitTest(raised.convert(badgePoint, from: fixture.window), with: nil))
    }

    @MainActor
    func testLiftedContentFollowsRowScaleAndTranslationPerFrameUnderRotation() throws {
        let fixture = try Fixture(#"""
        state rows = [1]
        state s = 1.0
        state dx = 0.0
        state dy = 0.0
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 100).id("m\(r)")
                        Rect().frame(width: 40, height: 20).fill("#ff0000").offset(x: 20, y: 10).id("badge\(r)")
                    }.scale(s).offset(x: dx, y: dy).frame(width: 200, height: 100).id("row\(r)")
                }
            }
        }.frame(width: 300, height: 400).id("scroll")
        """#)
        let rowLayer = try fixture.layer("row1")
        let badgeLayer = try fixture.layer("badge1")
        let rowStart = rowLayer.convert(rowLayer.bounds, to: fixture.window.layer)
        let start = CACurrentMediaTime()
        try withFrozenWindow(fixture.window, at: start) { localStart in
            fixture.view.runtime.animateNextFlush(1, curve: Self.linearCurve)
            fixture.view.runtime.set("s", .double(0.75))
            fixture.view.runtime.set("dx", .double(24))
            fixture.view.runtime.set("dy", .double(12))
            fixture.view.updateNow()
            CATransaction.flush()
            for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
                seek(fixture.window, to: localStart + Double(progress))
                let scale = 1 - 0.25 * progress
                let tx = 24 * progress
                let ty = 12 * progress
                let expectedRow = CGRect(
                    x: rowStart.midX - (rowStart.width * scale) / 2 + tx,
                    y: rowStart.midY - (rowStart.height * scale) / 2 + ty,
                    width: rowStart.width * scale,
                    height: rowStart.height * scale
                )
                let expectedBadge = CGRect(
                    x: expectedRow.minX + 20 * scale,
                    y: expectedRow.minY + 10 * scale,
                    width: 40 * scale,
                    height: 20 * scale
                )
                waitUntil {
                    guard let shownRow = self.presentedFrame(rowLayer, in: fixture.window),
                          let shownBadge = self.presentedFrame(badgeLayer, in: fixture.window) else { return false }
                    return abs(shownRow.minX - expectedRow.minX) <= 0.5 && abs(shownBadge.minX - expectedBadge.minX) <= 0.5
                }
                assertFrame(try XCTUnwrap(presentedFrame(rowLayer, in: fixture.window)), expectedRow)
                assertFrame(try XCTUnwrap(presentedFrame(badgeLayer, in: fixture.window)), expectedBadge)
            }
        }
    }

    @MainActor
    func testLiftedContentFollowsRowPressScalePerFrameUnderRotation() throws {
        let fixture = try Fixture(#"""
        state rows = [1]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(r)").frame(width: 200, height: 100).id("m\(r)")
                        Rect().frame(width: 40, height: 20).fill("#ff0000").offset(x: 20, y: 10).id("badge\(r)")
                    }.frame(width: 200, height: 100).pressScale(0.9).onTap {}.id("row\(r)")
                }
            }
        }.frame(width: 300, height: 400).id("scroll")
        """#)
        fixture.view.touchPressDelay = 0
        let row = try fixture.element("row1")
        let rowLayer = try fixture.layer("row1")
        let badgeLayer = try fixture.layer("badge1")
        let rowStart = rowLayer.convert(rowLayer.bounds, to: fixture.window.layer)
        let badgeRect = fixture.windowFrame(of: try fixture.element("badge1"))
        let touch = WindowContact(point: CGPoint(x: badgeRect.midX, y: badgeRect.midY))

        let pressStart = CACurrentMediaTime()
        try withFrozenWindow(fixture.window, at: pressStart) { localStart in
            fixture.view.beginTouchContact(touch)
            XCTAssertTrue(fixture.view.pressed === row)
            CATransaction.flush()
            for dt in [0.05, 0.15, 0.35] {
                seek(fixture.window, to: localStart + dt)
                waitUntil {
                    self.presentedFrame(rowLayer, in: fixture.window) != nil &&
                    self.presentedFrame(badgeLayer, in: fixture.window) != nil
                }
                let shownRow = try XCTUnwrap(presentedFrame(rowLayer, in: fixture.window))
                let shownBadge = try XCTUnwrap(presentedFrame(badgeLayer, in: fixture.window))
                let scale = shownRow.width / rowStart.width
                if dt == 0.05 { XCTAssertLessThan(scale, 0.99) }
                let expectedBadge = CGRect(
                    x: shownRow.minX + 20 * scale,
                    y: shownRow.minY + 10 * scale,
                    width: 40 * scale,
                    height: 20 * scale
                )
                assertFrame(shownBadge, expectedBadge)
            }
            let settledRow = try XCTUnwrap(presentedFrame(rowLayer, in: fixture.window))
            XCTAssertEqual(settledRow.width, rowStart.width * 0.9, accuracy: 0.5)
        }

        let releaseStart = CACurrentMediaTime()
        try withFrozenWindow(fixture.window, at: releaseStart) { localStart in
            fixture.view.endTouchContact(touch)
            CATransaction.flush()
            for dt in [0.05, 0.15, 0.35] {
                seek(fixture.window, to: localStart + dt)
                waitUntil {
                    self.presentedFrame(rowLayer, in: fixture.window) != nil &&
                    self.presentedFrame(badgeLayer, in: fixture.window) != nil
                }
                let shownRow = try XCTUnwrap(presentedFrame(rowLayer, in: fixture.window))
                let shownBadge = try XCTUnwrap(presentedFrame(badgeLayer, in: fixture.window))
                let scale = shownRow.width / rowStart.width
                if dt == 0.05 { XCTAssertGreaterThan(scale, 0.91) }
                let expectedBadge = CGRect(
                    x: shownRow.minX + 20 * scale,
                    y: shownRow.minY + 10 * scale,
                    width: 40 * scale,
                    height: 20 * scale
                )
                assertFrame(shownBadge, expectedBadge)
            }
            let restoredRow = try XCTUnwrap(presentedFrame(rowLayer, in: fixture.window))
            XCTAssertEqual(restoredRow.width, rowStart.width, accuracy: 0.5)
        }
    }

    @MainActor
    func testLiftedContentFollowsKeyedRowInsertAndRemoveFadesPerFrameUnderRotation() throws {
        let fixture = try Fixture(#"""
        state items = ["a", "b", "c"]
        ScrollView {
            List(spacing: 0) {
                for item in items key item {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(item)").frame(width: 200, height: 60).id("m-\(item)")
                        Rect().frame(width: 50, height: 20).fill("#ff0000").offset(x: 16, y: 12).id("badge-\(item)")
                    }.frame(width: 200, height: 60).background("#dddddd").id("row-\(item)")
                }
            }.id("rows")
        }.frame(width: 300, height: 400).id("scroll")
        """#)
        fixture.view.structuralRowFadeListIDs = ["rows"]
        let oldBadgeLayer = try fixture.layer("badge-b")
        let oldFillLayer = try XCTUnwrap(fixture.media["fill:b"]?.view.layer)
        let oldBadgeFrame = oldBadgeLayer.convert(oldBadgeLayer.bounds, to: fixture.window.layer)

        let start = CACurrentMediaTime()
        try withFrozenWindow(fixture.window, at: start) { localStart in
            fixture.view.runtime.animateNextFlush(1, curve: Self.linearCurve)
            fixture.view.runtime.set("items", .list([.string("a"), .string("new"), .string("c")]))
            fixture.view.updateNow()
            CATransaction.flush()

            let ghost = try XCTUnwrap(fixture.view.keyedRowGhosts.first)
            XCTAssertTrue(ghost.ownsRaised(oldBadgeLayer))
            let newBadgeLayer = try fixture.layer("badge-new")
            let newFillLayer = try XCTUnwrap(fixture.media["fill:new"]?.view.layer)

            for progress in [0.0, 0.25, 0.5, 0.75, 1.0] {
                seek(fixture.window, to: localStart + progress)
                let expectedIn = Float(progress)
                let expectedOut = Float(1 - progress)
                waitUntil {
                    guard let inBadge = self.effectivePresentedOpacity(newBadgeLayer, in: fixture.window),
                          let outBadge = self.effectivePresentedOpacity(oldBadgeLayer, in: fixture.window) else { return false }
                    return abs(inBadge - expectedIn) <= 0.03 && abs(outBadge - expectedOut) <= 0.03
                }
                let inBadge = try XCTUnwrap(effectivePresentedOpacity(newBadgeLayer, in: fixture.window))
                let inFill = try XCTUnwrap(effectivePresentedOpacity(newFillLayer, in: fixture.window))
                let outBadge = try XCTUnwrap(effectivePresentedOpacity(oldBadgeLayer, in: fixture.window))
                let outFill = try XCTUnwrap(effectivePresentedOpacity(oldFillLayer, in: fixture.window))
                XCTAssertEqual(inBadge, inFill, accuracy: 0.02)
                XCTAssertEqual(outBadge, outFill, accuracy: 0.02)
                assertFrame(try XCTUnwrap(presentedFrame(oldBadgeLayer, in: fixture.window)), oldBadgeFrame)
            }
        }
    }

    @MainActor
    func testLiftedContentFollowsInsertedBlockSlideAndFadePerFrameUnderRotation() throws {
        let fixture = try Fixture(#"""
        meta structuralAnimation = 0
        state items = [0, 1, 2, 3, 4, 5, 6, 7]
        ScrollView(anchor: .bottom) {
            List(spacing: 0) {
                for item in items key item {
                    ZStack(alignment: .topLeading) {
                        Media("fill:\(item)").frame(width: 260, height: 56).id("m\(item)")
                        Rect().frame(width: 60, height: 22).fill("#ff0000").offset(x: 20, y: 14).id("badge\(item)")
                    }.frame(width: 260, height: 56).background("#dddddd").id("row\(item)")
                }
            }
        }.frame(width: 300, height: 400).id("scroll")
        """#)
        fixture.view.applyAnchored(in: fixture.scroll, anchor: .edge(.bottom)) {}

        let start = CACurrentMediaTime()
        try withFrozenWindow(fixture.window, at: start) { localStart in
            let block = LoomInsertedBlock(keys: [.int(8), .int(9)], edge: .bottom, fades: true)
            fixture.view.applyAnchored(in: fixture.scroll, anchor: .edge(.bottom),
                                       transition: .animated(duration: 1, curve: Self.linearCurve),
                                       insertedBlock: block) {
                fixture.view.runtime.set("items", .list((0..<10).map(Value.int)))
            }
            let badge8 = try fixture.layer("badge8")
            let fill8 = try XCTUnwrap(fixture.media["fill:8"]?.view.layer)
            let badgeEnd = badge8.convert(badge8.bounds, to: fixture.window.layer)
            let fillEnd = fill8.convert(fill8.bounds, to: fixture.window.layer)
            let dx = badgeEnd.minX - fillEnd.minX
            let dy = badgeEnd.minY - fillEnd.minY

            for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
                seek(fixture.window, to: localStart + Double(progress))
                let expectedAlpha = Float(progress)
                waitUntil {
                    guard let badgeAlpha = self.effectivePresentedOpacity(badge8, in: fixture.window),
                          let fillAlpha = self.effectivePresentedOpacity(fill8, in: fixture.window),
                          self.presentedFrame(badge8, in: fixture.window) != nil,
                          self.presentedFrame(fill8, in: fixture.window) != nil else { return false }
                    return abs(badgeAlpha - expectedAlpha) <= 0.03 && abs(fillAlpha - expectedAlpha) <= 0.03
                }
                let shownBadge = try XCTUnwrap(presentedFrame(badge8, in: fixture.window))
                let shownFill = try XCTUnwrap(presentedFrame(fill8, in: fixture.window))
                XCTAssertEqual(shownBadge.minX - shownFill.minX, dx, accuracy: 0.5)
                XCTAssertEqual(shownBadge.minY - shownFill.minY, dy, accuracy: 0.5)
                XCTAssertEqual(try XCTUnwrap(effectivePresentedOpacity(badge8, in: fixture.window)),
                               try XCTUnwrap(effectivePresentedOpacity(fill8, in: fixture.window)), accuracy: 0.02)
            }
        }
    }

    @MainActor
    func testAttachmentLiftedContentOverHostedFillKeepsIdleOpacityAndFollowsScrollUnderRotation() throws {
        let fixture = try Fixture(#"""
        state rows = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    ZStack(alignment: .topLeading) {
                        Media("row:\(row)").frame(width: 260, height: 60).id("rm\(row)")
                        Rect().frame(width: 50, height: 20).fill("#000000").id("rb\(row)")
                        if row == 0 {
                            ZStack(alignment: .center) {
                                Media("pillFill").frame(width: 100, height: 28).id("pillFill")
                                Rect().frame(width: 56, height: 16).fill("#ff0000").id("pillLabel")
                            }.frame(width: 100, height: 28)
                                .attach(id: "band", through: 9, edge: .top, floating: true, idle: ["delay": 0.3])
                        }
                    }.opacity(0.4).frame(width: 260, height: 60)
                }
            }
        }.frame(width: 300, height: 240).id("scroll")
        """#, colorForName: { name in name == "pillFill" ? .blue : .green })
        let clock = Clock()
        clock.install(on: fixture.view)
        fixture.view.scroll(fixture.scroll, toOffset: 180, animated: false)
        fixture.view.updateNow()
        CATransaction.flush()

        let doc = try fixture.document()
        let rowRaised = try XCTUnwrap(doc.raised)
        let attachRaised = try XCTUnwrap(doc.attachmentRaised)
        let rowFill = try XCTUnwrap(fixture.media["row:3"]?.view)
        let pillFill = try XCTUnwrap(fixture.media["pillFill"]?.view)
        let indices = [rowFill, rowRaised, pillFill, attachRaised].compactMap { v in doc.subviews.firstIndex { $0 === v } }
        XCTAssertEqual(indices.count, 4)
        XCTAssertEqual(indices, indices.sorted())

        let pillAnchor = try fixture.anchor("pillLabel")
        let rowAnchor = try fixture.anchor("rb3")
        XCTAssertTrue(pillAnchor.isAttachment)
        XCTAssertEqual(rowAnchor.layer.opacity, 0.4, accuracy: 0.001)
        XCTAssertEqual(pillAnchor.layer.opacity, 1, accuracy: 0.001)

        let proxyView = try XCTUnwrap(pillAnchor.attachmentProxy?.view)
        XCTAssertEqual(proxyView.alpha, 0, accuracy: 0.001)
        XCTAssertEqual(pillFill.alpha, 0, accuracy: 0.001)

        let pillLabelLayer = try fixture.layer("pillLabel")
        let hiddenLabelFrame = pillLabelLayer.convert(pillLabelLayer.bounds, to: fixture.window.layer)
        XCTAssertFalse(fixture.window.hitTest(CGPoint(x: hiddenLabelFrame.midX, y: hiddenLabelFrame.midY), with: nil) === fixture.view)

        fixture.view.setAttachmentTracking(true, in: fixture.scroll)
        CATransaction.flush()
        XCTAssertEqual(proxyView.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(pillFill.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(proxyView.layer.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.3)

        fixture.view.scroll(fixture.scroll, toOffset: 240, animated: false)
        CATransaction.flush()
        let labelAfterScroll = pillLabelLayer.convert(pillLabelLayer.bounds, to: fixture.window.layer)
        let fillAfterScroll = pillFill.convert(pillFill.bounds, to: fixture.window)
        XCTAssertEqual(labelAfterScroll.midX, fillAfterScroll.midX, accuracy: 0.5)
        XCTAssertEqual(labelAfterScroll.midY, fillAfterScroll.midY, accuracy: 0.5)
        XCTAssertTrue(fixture.window.hitTest(CGPoint(x: labelAfterScroll.midX, y: labelAfterScroll.midY), with: nil) === fixture.view)

        let pixels = fixture.snapshot()
        XCTAssertEqual(pixels.color(x: Int(labelAfterScroll.midX), y: Int(labelAfterScroll.midY)), .red)
        XCTAssertEqual(pixels.color(x: Int(fillAfterScroll.minX + 4), y: Int(fillAfterScroll.midY)), .blue)

        fixture.view.setAttachmentTracking(false, in: fixture.scroll)
        clock.advance(0.31)
        XCTAssertEqual(proxyView.alpha, 0, accuracy: 0.001)
        XCTAssertEqual(proxyView.layer.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.4)
    }
}
#endif
