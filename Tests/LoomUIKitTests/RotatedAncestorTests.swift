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
    ZStack(alignment: .topLeading) {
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
    }
    """

    @MainActor
    func testAttachmentTrimsTheUprightTopUnderRotation() async throws {
        let fixture = try Fixture("""
        state rows = [0, 1, 2, 3, 4, 5, 6, 7]
        ZStack(alignment: .topLeading) {
            ScrollView {
                List(spacing: 0) {
                    for row in rows key row {
                        ZStack(alignment: .topLeading) {
                            Rect().frame(width: 260, height: 56)
                            if row == 1 {
                                Media("band").frame(width: 96, height: 34).id("band")
                                    .attach(id: "band", through: 5, edge: .top, trimEdge: .top)
                            }
                        }.bandTrim(row == 1 ? 76 : (row == 2 ? 8 : 0))
                    }
                }
            }.frame(width: 260, height: 300).contentInsets(top: 17).id("scroll")
        }
        """)
        _ = fixture.hostLeaf()
        let band = try fixture.hostedFrame("band")
        let viewport = fixture.windowFrame(of: fixture.scroll)
        for (offset, expectedY, parked): (CGFloat, CGFloat, Bool) in [(45, 92, false), (160, 17, true)] {
            fixture.view.scroll(fixture.scroll, toOffset: offset, animated: false)
            let frame = band.frame(in: fixture.window)
            XCTAssertEqual(frame.minY, viewport.minY + expectedY, accuracy: 0.5)
            assertFrame(band.native.convert(band.native.bounds, to: fixture.window), frame)
            XCTAssertEqual(fixture.view.attachmentState(id: .string("band"), in: fixture.scroll)?.parked, parked)
        }
    }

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

    @MainActor
    func testPanDownRevealsEarlierContent() async throws {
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

    @MainActor
    func testGlideKeyframesSignAndPresentedOffset() async throws {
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

    @MainActor
    func testHostedLeafWindowFrameEqualsElementFrame() async throws {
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

    @MainActor
    func testAttachmentWindowFrameParksAtScreenEdge() async throws {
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

    @MainActor
    func testMenuSourceRectInWindowSpace() async throws {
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

    @MainActor
    func testAccessibilityFramesInViewSpace() async throws {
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

    @MainActor
    func testDefaultRenderingMatchesUnrotatedHost() async throws {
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

    @MainActor
    func testCarouselExitStripCarriesHostedRowAndAttachmentDuringUserScroll() async throws {
        let fixture = try motionFixture(bandEdge: .top)
        let view = fixture.view
        let scroll = fixture.scroll
        view.applyAnchored(in: scroll, anchor: .edge(.top)) {}
        let row = try fixture.hostedFrame("row2")
        let band = try fixture.hostedFrame("band")
        let before = [row, band].map { $0.frame(in: fixture.window) }
        let viewport = fixture.windowFrame(of: scroll)
        XCTAssertEqual(viewport.height, 300, accuracy: 0.5)
        XCTAssertTrue(before.allSatisfy { viewport.intersects($0) })
        try assertSample(in: fixture, [(row, before[0]), (band, before[1])])

        let target = LoomRowTarget(key: .int(21), edge: .top) { _ in .distance(0) }
        var correction: CGFloat = 0
        let curve = LoomViewportCurve.animation { delta in
            correction = delta
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(cgPoint: CGPoint(x: 0, y: delta))
            animation.toValue = NSValue(cgPoint: .zero)
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            animation.duration = 1
            return animation
        }
        let carousel = LoomCarouselPolicy(margin: 0, entry: .fromTop, fadesEnteringRows: true)
        let motion = LoomViewportMotion(curve: curve, duration: 1, continuesUnderTouch: true, carousel: carousel)
        let outcome = view.applyAnchored(in: scroll, target: target, motion: motion) {
            fixture.setRows(20..<28)
        }
        XCTAssertEqual(outcome.motion, .carousel(fullReplace: true))
        XCTAssertLessThan(correction, -viewport.height / 2)
        let incoming = try fixture.hostedFrame("row21")
        let destination = incoming.frame(in: fixture.window)
        XCTAssertEqual(destination.minY, viewport.minY, accuracy: 0.5)
        try withFrozenViewport(in: fixture) { start in
            try assertSample(in: fixture, at: start, [
                (row, before[0]), (band, before[1]), (incoming, destination.offsetBy(dx: 0, dy: correction)),
            ])

            for progress in [CGFloat(0.25), 0.5, 0.75] {
                let travel = -correction * progress
                let sample = start + Double(progress)
                let exiting = [
                    (row, before[0].offsetBy(dx: 0, dy: travel)),
                    (band, before[1].offsetBy(dx: 0, dy: travel)),
                ]
                try assertSample(in: fixture, at: sample, exiting)
                if progress == 0.5 {
                    let offset = scroll.scrollOffset.y
                    view.scrollByUser(scroll, by: 14)
                    XCTAssertEqual(scroll.scrollOffset.y, offset + 14, accuracy: 0.5)
                    XCTAssertTrue(view.viewportMotionInFlight(in: scroll))
                    try assertSample(in: fixture, at: sample, exiting + [
                        (incoming, destination.offsetBy(dx: 0, dy: correction * (1 - progress) - 14)),
                    ])
                }
            }
        }
    }

    @MainActor
    func testInsertedBlockMovesHostedLeavesAndSurvivingAttachment() async throws {
        let fixture = try motionFixture()
        let view = fixture.view
        let scroll = fixture.scroll
        view.applyAnchored(in: scroll, anchor: .edge(.bottom), insets: LoomAnchoredInsets(top: 8, bottom: 12)) {}
        let survivor = try fixture.hostedFrame("row7")
        let band = try fixture.hostedFrame("band")
        let survivorBefore = survivor.frame(in: fixture.window)
        let bandBefore = band.frame(in: fixture.window)
        let insetEdge = fixture.windowFrame(of: scroll).maxY - 12
        XCTAssertEqual(survivorBefore.maxY, insetEdge, accuracy: 0.5)
        XCTAssertEqual(bandBefore.maxY, insetEdge, accuracy: 0.5)
        try assertSample(in: fixture, [(survivor, survivorBefore), (band, bandBefore)])

        let block = LoomInsertedBlock(keys: [.int(8), .int(9)], edge: .bottom, fades: true)
        view.applyAnchored(in: scroll, anchor: .edge(.bottom),
                           transition: .animated(duration: 1, curve: Self.linearCurve), insertedBlock: block) {
            fixture.setRows(0..<10)
        }
        let first = try fixture.hostedFrame("row8")
        let last = try fixture.hostedFrame("row9")
        let firstEnd = first.frame(in: fixture.window)
        let lastEnd = last.frame(in: fixture.window)
        let blockHeight = firstEnd.height + lastEnd.height
        XCTAssertEqual(blockHeight, 112, accuracy: 0.5)
        XCTAssertEqual(lastEnd.maxY, insetEdge, accuracy: 0.5)
        XCTAssertEqual(firstEnd.maxY, lastEnd.minY, accuracy: 0.5)
        try withFrozenViewport(in: fixture) { start in
            for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
                let remaining = blockHeight * (1 - progress)
                try assertSample(in: fixture, at: start + Double(progress), [
                    (first, firstEnd.offsetBy(dx: 0, dy: remaining)),
                    (last, lastEnd.offsetBy(dx: 0, dy: remaining)),
                    (survivor, survivorBefore.offsetBy(dx: 0, dy: -blockHeight * progress)),
                    (band, bandBefore.offsetBy(dx: 0, dy: -blockHeight * progress)),
                ])
            }
        }
    }

    @MainActor
    func testHeldBottomEdgeMovesHostedRowAndAttachmentWithoutChangingInsets() async throws {
        let fixture = try motionFixture()
        let view = fixture.view
        let scroll = fixture.scroll
        let insets = LoomAnchoredInsets(top: 8, bottom: 12)
        view.applyAnchored(in: scroll, anchor: .edge(.bottom), insets: insets) {}
        let row = try fixture.hostedFrame("row7")
        let band = try fixture.hostedFrame("band")
        let rowBefore = row.frame(in: fixture.window)
        let bandBefore = band.frame(in: fixture.window)
        let offset = scroll.scrollOffset.y
        let start = CACurrentMediaTime()
        try withFrozenLayers([fixture.window.layer], at: start) {
            view.holdEdge(.bottom, displacement: 36, movesContent: false, in: scroll)
            XCTAssertEqual(view.edgeDisplacement(of: scroll, at: .bottom), 36, accuracy: 0.5)
            XCTAssertEqual(scroll.scrollOffset.y, offset, accuracy: 0.5)
            try assertSample(in: fixture, at: start, [(row, rowBefore), (band, bandBefore)])

            view.holdEdge(.bottom, displacement: 0, movesContent: false, in: scroll)
            view.holdEdge(.bottom, displacement: 36, movesContent: true, in: scroll)
            XCTAssertEqual(scroll.scrollOffset.y, offset + 36, accuracy: 0.5)
            XCTAssertEqual(scroll.contentInsetTop, insets.top, accuracy: 0.5)
            XCTAssertEqual(scroll.contentInsetBottom, insets.bottom, accuracy: 0.5)
            try assertSample(in: fixture, at: start, [
                (row, rowBefore.offsetBy(dx: 0, dy: -36)),
                (band, bandBefore.offsetBy(dx: 0, dy: -36)),
            ])

            view.holdEdge(.bottom, displacement: 0, movesContent: true, in: scroll)
            XCTAssertEqual(scroll.scrollOffset.y, offset, accuracy: 0.5)
            try assertSample(in: fixture, at: start, [(row, rowBefore), (band, bandBefore)])
        }
    }

    @MainActor
    func testInsetMotionMovesHostedWitnessAndParkedAttachmentOnTheirEdges() async throws {
        let fixture = try motionFixture(floatingBand: true)
        let view = fixture.view
        let scroll = fixture.scroll
        let anchor = LoomTransactionAnchor.row(key: .int(5), offsetFromInsetEdge: 20, edge: .bottom)
        view.applyAnchored(in: scroll, anchor: anchor, insets: LoomAnchoredInsets(top: 8, bottom: 12)) {}
        let viewport = fixture.windowFrame(of: scroll)
        let row = try fixture.hostedFrame("row5")
        let band = try fixture.hostedFrame("band")
        let rowBefore = row.frame(in: fixture.window)
        let bandBefore = band.frame(in: fixture.window)
        XCTAssertEqual(rowBefore.maxY, viewport.maxY - 32, accuracy: 0.5)
        XCTAssertEqual(bandBefore.maxY, viewport.maxY - 12, accuracy: 0.5)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scroll)?.parked, true)
        try assertSample(in: fixture, [(row, rowBefore), (band, bandBefore)])

        let motion = LoomViewportMotion(curve: .curve(Self.linearCurve), duration: 1)
        view.applyAnchored(in: scroll, anchor: anchor, insets: LoomAnchoredInsets(top: 8, bottom: 84), motion: motion) {}
        XCTAssertEqual(row.frame(in: fixture.window).maxY, viewport.maxY - 104, accuracy: 0.5)
        XCTAssertEqual(band.frame(in: fixture.window).maxY, viewport.maxY - 84, accuracy: 0.5)
        XCTAssertTrue(view.viewportMotionInFlight(in: scroll))
        try withFrozenViewport(in: fixture) { start in
            for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
                try assertSample(in: fixture, at: start + Double(progress), [
                    (row, rowBefore.offsetBy(dx: 0, dy: -72 * progress)),
                    (band, bandBefore.offsetBy(dx: 0, dy: -72 * progress)),
                ])
            }
        }
    }

    @MainActor
    func testOmittedMotionAndBlockMatchPlainUpdateUnderRotation() async throws {
        let plain = try motionFixture()
        let anchored = try motionFixture()
        plain.setRows(0..<10)
        plain.view.updateNow()
        anchored.view.applyAnchored(in: anchored.scroll, anchor: .automatic) {
            anchored.setRows(0..<10)
        }

        XCTAssertEqual(anchored.scroll.scrollOffset.y, plain.scroll.scrollOffset.y, accuracy: 0.5)
        XCTAssertFalse(anchored.view.viewportMotionInFlight(in: anchored.scroll))
        assertFrame(try anchored.hostedFrame("row9").frame(in: anchored.window),
                    try plain.hostedFrame("row9").frame(in: plain.window))
        assertFrame(try anchored.hostedFrame("band").frame(in: anchored.window),
                    try plain.hostedFrame("band").frame(in: plain.window))
        XCTAssertEqual(try XCTUnwrap(anchored.snapshot().pngData()), try XCTUnwrap(plain.snapshot().pngData()))
    }

    private static let linearCurve = LoomCurve.timed(.named("linear"), duration: 1, delay: 0)

    @MainActor
    private func motionFixture(bandEdge: LoomScrollEdge = .bottom, floatingBand: Bool = false) throws -> Fixture {
        let edge = bandEdge == .top ? "top" : "bottom"
        let fixture = try Fixture("""
        meta structuralAnimation = 0
        state rows = [0, 1, 2, 3, 4, 5, 6, 7]
        ZStack(alignment: .topLeading) {
            ScrollView(anchor: .bottom) {
                List(spacing: 0) {
                    for row in rows key row {
                        ZStack(alignment: .topLeading) {
                            Media("row\\(row)").frame(width: 260, height: 56).id("row\\(row)")
                            if row == 0 {
                                Media("band").frame(width: 84, height: 24).id("band")
                                    .attach(id: "band", through: 7, edge: .\(edge), floating: \(floatingBand))
                            }
                        }.frame(width: 260, height: 56).background("#dddddd")
                    }
                }
            }.frame(width: 260, height: 300).id("scroll")
        }
        """)
        fixture.view.mediaFollowsScroll = true
        fixture.view.media = { _, _ in Leaf() }
        fixture.view.updateNow()
        return fixture
    }

    @MainActor
    private func withFrozenViewport(in fixture: Fixture, _ sample: (CFTimeInterval) throws -> Void) throws {
        let content = try fixture.scrollLayer().content
        let track = try XCTUnwrap(content.animation(forKey: LoomProgrammaticScroll.key))
        let start = content.convertTime(track.beginTime, to: nil)
        let windowLayer = fixture.window.layer
        let localStart = windowLayer.convertTime(start, from: nil)
        try withFrozenLayers([windowLayer], at: start) { try sample(localStart) }
    }

    @MainActor
    private func assertSample(in fixture: Fixture, at time: CFTimeInterval? = nil, _ frames: [(HostedFrame, CGRect)],
                              file: StaticString = #filePath, line: UInt = #line) throws {
        if let time {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fixture.window.layer.timeOffset = time
            CATransaction.commit()
        }
        CATransaction.flush()
        waitUntil({
            frames.allSatisfy { frame, expected in
                guard let row = presentedFrame(frame.layer, in: fixture.window),
                      let native = presentedFrame(frame.native.layer, in: fixture.window) else { return false }
                return abs(row.minY - expected.minY) <= 0.5 && abs(native.minY - expected.minY) <= 0.5
            }
        }, file: file, line: line)
        for (frame, expected) in frames {
            XCTAssertTrue(frame.native.window === fixture.window, file: file, line: line)
            assertFrame(try XCTUnwrap(presentedFrame(frame.layer, in: fixture.window), file: file, line: line),
                        expected, file: file, line: line)
            assertFrame(try XCTUnwrap(presentedFrame(frame.native.layer, in: fixture.window), file: file, line: line),
                        expected, file: file, line: line)
        }
    }

    @MainActor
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

    private struct HostedFrame {
        let layer: CALayer
        let native: UIView

        @MainActor
        func frame(in window: UIWindow) -> CGRect { layer.convert(layer.bounds, to: window.layer) }
    }

    @MainActor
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

        func setRows(_ rows: Range<Int>) { view.runtime.set("rows", .list(rows.map(Value.int))) }

        func hostedFrame(_ id: String) throws -> HostedFrame {
            let element = try element(id)
            return HostedFrame(layer: try XCTUnwrap(element.renderObject as? CALayer),
                               native: try XCTUnwrap(view.nativeView(for: element)))
        }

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
        let view: UIView
        let inner: UIView
        var followsAncestorMotion: Bool { true }

        @MainActor
        init() {
            view = UIView()
            inner = UIView()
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
