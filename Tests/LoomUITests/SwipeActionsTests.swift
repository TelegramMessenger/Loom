import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SwipeActionsTests: XCTestCase {
    static let source = """
    state items = []
    ScrollView {
        List(spacing: 0) {
            for item in items key item.id {
                Rect().fill(.card).frame(height: 62).fillWidth()
                    .reveal(leading: [["id": "read", "title": "Read", "color": "#8e8e93"]], trailing: [["id": "pin", "title": "Pin", "color": "#34c759"], ["id": "delete", "title": "Delete", "color": "#ff3b30", "destructive": true], ["id": "archive", "title": "Archive", "color": "#8e8e93", "fill": true]], surface: "#e5e5ea") { emit("reveal", item.id, action) }
            }
        }
    }
    """

    func make(source: String = SwipeActionsTests.source, media: LoomNativeControlFactory? = nil) throws -> (LoomView, NSWindow, Box) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        view.media = media
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.runtime.set("items", .list((0..<20).map { .record(["id": .int($0)]) }))
        view.updateNow()
        let box = Box()
        view.onEmit = { [weak box] name, args in box?.events.append((name, args)) }
        return (view, window, box)
    }

    final class Box { var events: [(String, [Value])] = [] }

    private final class NativeMedia: LoomNativeControl {
        let view = NSView()

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    static func waitForSimulation() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    func row(_ view: LoomView, _ i: Int) -> CALayer? {
        view.runtime.lazyForEaches.first?.lazyRows?[i]?.children.first?.renderObject as? CALayer
    }

    func testCompilesToRevealProps() throws {
        let doc = try Document(data: LoomCompiler.compile(Self.source).encoded())
        let props = doc.nodes.flatMap { $0.props.map(\.key) }
        XCTAssertTrue(props.contains(.reveal))
        XCTAssertTrue(props.contains(.onReveal))
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().reveal(sideways: []) { }")) { error in
            let message = "reveal takes leading:, trailing:, trailingInset:, leadingInset:, style:, surface:, surfaceRadius:, surfaceInset:, edge:, "
                + "pillMinWidth:, pillHeight:, pillFontSize:, pillCornerRadius:, pillMargin:, separators:, drag: and an action block"
            XCTAssertTrue(String(describing: error).contains(message))
        }
    }

    func testItemListModelCloseAllowsAnOptionSwapAndReportsFullSwipe() throws {
        let (view, window, box) = try make(source: """
        state option = "mute"
        Rect().fill(.card).frame(width: 400, height: 62).id("row")
            .reveal(style: "itemList", trailing: [["id": option, "title": option, "actionPolicy": "modelClose"]]) {
                emit("reveal", action, source)
                option = "unmute"
            }
        """)
        defer { window.close() }
        let row = try XCTUnwrap(view.element(id: "row"))
        XCTAssertTrue(view.beginReveal(row, direction: -1))
        let session = try XCTUnwrap(view.revealSession)
        view.updateReveal(translation: -390, velocity: -500)
        view.endReveal(translation: -390, velocity: -500)
        view.updateNow()
        XCTAssertEqual(box.events.first?.1, [.string("mute"), .string("fullSwipe")])
        XCTAssertTrue(view.revealSession === session)
        XCTAssertEqual(session.options.first?.id, "unmute")
        XCTAssertGreaterThan(session.motion.body.target, 0)
        view.closeReveal(animated: false)
        XCTAssertNil(view.revealSession)
    }

    func testItemListLeadingInsetIsAcceptedAndIgnoredOnMacOS() throws {
        let (view, window, _) = try make(source: """
        Rect().fill(.card).frame(width: 400, height: 62).id("row")
            .reveal(style: "itemList", leadingInset: 24, leading: [["id": "pin", "title": "Pin"]]) { }
        """)
        defer { window.close() }
        let row = try XCTUnwrap(view.element(id: "row"))
        XCTAssertTrue(view.beginReveal(row, direction: 1))
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertEqual(session.motion.parameters.sideInset, 0)
        XCTAssertEqual(session.motion.parameters.openDistance, 80)
        view.updateReveal(translation: 80, velocity: 0)
        let frame = session.frame(session.motion)
        let pill = try XCTUnwrap(frame.buttons.first)
        XCTAssertEqual(pill.slot.minX + pill.background.minX, 10, accuracy: 1 / session.scale)
    }

    func testItemListPillUsesExplicitGeometryFontAndTrailingSafeInset() throws {
        let (view, window, _) = try make(source: """
        Rect().fill(.card).frame(width: 400, height: 62).id("row")
            .reveal(style: "itemList", trailingInset: 12, pillMinWidth: 60, pillHeight: 32, pillFontSize: 15,
                pillCornerRadius: 14, pillMargin: 10, trailing: [["id": "delete", "title": "Delete"]]) { }
        """)
        defer { window.close() }
        let row = try XCTUnwrap(view.element(id: "row"))
        XCTAssertTrue(view.beginReveal(row, direction: -1))
        let session = try XCTUnwrap(view.revealSession)
        let button = try XCTUnwrap(session.buttons.first)
        let font = NSFont.systemFont(ofSize: 15, weight: .regular)
        let expected = LoomSwipeButton.titleImage("Delete", font: font, color: button.option.iconColor, scale: session.scale).1
        XCTAssertEqual(button.titleSize, expected)
        let width = max(60, ceil(expected.width + 16))
        XCTAssertEqual(session.motion.parameters.openDistance, Double(width + 32))
        view.updateReveal(translation: -110, velocity: 0)
        let frame = session.frame(session.motion)
        let pill = try XCTUnwrap(frame.buttons.first)
        XCTAssertEqual(pill.background.size, CGSize(width: width, height: 32))
        XCTAssertEqual(pill.radius, 14)
        XCTAssertEqual(frame.strip.maxX - (frame.strip.minX + pill.slot.minX + pill.background.maxX), 22, accuracy: 0.5)
    }

    func testItemListMotionSettlesTheMeasuredOpenAndCloseDistances() {
        var motion = LoomSwipeMotion()
        motion.configure(LoomSwipeParameters(width: 402, buttonWidth: 60, count: 1, isDestructive: true, itemList: true))
        motion.begin()
        motion.change(translation: 110, velocity: 540, distanceFromCommitEdge: 250)
        XCTAssertEqual(motion.body.value, 110)
        XCTAssertEqual(motion.buttonGeometry.first?.width, 60)
        XCTAssertFalse(motion.end(translation: 110, velocity: 540, cancelled: false))
        for _ in 0..<48 { motion.advance(by: 1.0 / 120) }
        XCTAssertEqual(motion.body.value, 80, accuracy: 1.3)
        motion.settle(to: motion.parameters.openDistance, velocity: 0, animated: false)

        motion.begin()
        motion.change(translation: -110, velocity: -450, distanceFromCommitEdge: 385)
        XCTAssertEqual(motion.body.value, -pow(30, 0.7), accuracy: 1e-9)
        XCTAssertEqual(motion.buttonGeometry.first?.width, 60)
        XCTAssertFalse(motion.end(translation: -110, velocity: -450, cancelled: false))
        var peak = -motion.body.value
        var returnedAt: Double?
        for frame in 1...90 {
            motion.advance(by: 1.0 / 120)
            peak = max(peak, -motion.body.value)
            if returnedAt == nil, abs(motion.body.value) <= 1 {
                returnedAt = Double(frame) / 120
                XCTAssertNotEqual(motion.body.value, 0)
            }
        }
        XCTAssertEqual(peak, 10, accuracy: 1)
        XCTAssertEqual(returnedAt ?? .infinity, 0.35, accuracy: 0.04)
    }

    func testItemListIconCaptionKeepsThePillGeometryAndFadesDuringFullSwipe() throws {
        for height in [58, 98] {
            let (view, window, box) = try make(source: """
            VStack(spacing: 0) {
                Rect().fill(.card).frame(width: 400, height: \(height)).id("row")
                    .reveal(style: "itemList", trailing: [["id": "hide", "title": "A long localized caption", "icon": "thumb",
                        "color": "#334455", "iconColor": "#eeddaa", "textColor": "#667788"]]) { emit("picked", action) }
            }
            """)
            defer { window.close() }
            var cap: CGFloat?
            var foreground: CGColor?
            view.makeRevealIcon = { _, color, maxSide, _ in
                cap = maxSide
                foreground = color
                return LoomRevealIcon(layer: CALayer(), size: CGSize(width: 22, height: 22), verticalOffset: 0, setPlaying: { _ in })
            }
            let row = try XCTUnwrap(view.element(id: "row"))
            XCTAssertTrue(view.beginReveal(row, direction: -1))
            let session = try XCTUnwrap(view.revealSession)
            let button = try XCTUnwrap(session.buttons.first)
            XCTAssertEqual(session.size.height, CGFloat(height))
            let compact = height == 58
            let shape = compact ? CGSize(width: 60, height: 32) : CGSize(width: 50, height: 50)
            let width: CGFloat = compact ? 70 : 60
            XCTAssertEqual(cap, compact ? 24 : 40)
            XCTAssertEqual(foreground, button.option.iconColor)
            XCTAssertEqual(button.background.backgroundColor, button.option.color)
            XCTAssertEqual(button.titleSize, LoomSwipeButton.titleImage(button.option.title,
                font: NSFont.systemFont(ofSize: 11, weight: .regular), color: button.option.textColor, scale: session.scale, maxWidth: width).1)
            XCTAssertLessThanOrEqual(button.titleSize.width, width)
            XCTAssertEqual(session.metrics.expandedIconInset, compact ? 16 : 20)
            XCTAssertEqual(session.motion.parameters.openDistance, Double(shape.width + 20))

            view.updateReveal(translation: -290, velocity: -500)
            var motion = session.motion
            XCTAssertTrue(motion.isArmed)
            for _ in 0..<24 { motion.advance(by: 1.0 / 120) }
            let frame = try XCTUnwrap(session.frame(motion).buttons.first)
            XCTAssertEqual(frame.background.size, shape)
            XCTAssertEqual(frame.slot.width, width)
            XCTAssertEqual(frame.icon.midX, shape.width / 2, accuracy: 1 / session.scale)
            XCTAssertEqual(frame.icon.midY, shape.height / 2, accuracy: 1 / session.scale)
            XCTAssertEqual(frame.title.minY - frame.background.maxY, 4, accuracy: 1 / session.scale)
            XCTAssertLessThan(frame.titleOpacity, 1)
            view.endReveal(translation: -290, velocity: -500)
            XCTAssertEqual(box.events.map(\.0), ["picked"])
            XCTAssertEqual(session.motion.body.target, 0)
        }
    }

    func testDragOffsetsFollowMotionAndSettleIsKeyframed() throws {
        let (view, window, _) = try make()
        defer { window.close() }
        let layer = try XCTUnwrap(row(view, 1))
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 62 + 30), direction: -1))
        let s = try XCTUnwrap(view.revealSession)
        XCTAssertEqual(s.options.map(\.id), ["pin", "delete", "archive"])
        view.updateReveal(translation: -60, velocity: 0)
        XCTAssertEqual(layer.transform.m41, -60, accuracy: 0.001)
        XCTAssertEqual(s.container.bounds.width, 60, accuracy: 0.001)
        XCTAssertTrue(s.container.superlayer === layer)
        XCTAssertEqual(layer.convert(s.container.position, to: layer.superlayer).x, 340, accuracy: 0.001)
        XCTAssertNil(layer.animation(forKey: "loom.reveal.transform"))
        view.updateReveal(translation: -150, velocity: 0)
        view.endReveal(translation: -150, velocity: 0)
        XCTAssertNil(layer.animation(forKey: "loom.reveal.transform"), "the settle is simulated once per run loop pass, after the input handlers")
        XCTAssertEqual(layer.transform.m41, -150, accuracy: 0.001)
        Self.waitForSimulation()
        XCTAssertNotNil(layer.animation(forKey: "loom.reveal.transform"), "settle runs as a keyframe animation")
        let open = s.motion.parameters.openDistance
        XCTAssertGreaterThan(open, 60)
        XCTAssertEqual(layer.transform.m41, -CGFloat((open * 2).rounded() / 2), accuracy: 0.001, "the model is the rest state")
        let a = try XCTUnwrap(layer.animation(forKey: "loom.reveal.transform") as? CAKeyframeAnimation)
        XCTAssertGreaterThan(a.duration, 0.3)
        XCTAssertEqual(a.keyPath, "transform.translation.x", "a translation-only track animates one number")
        XCTAssertEqual((a.values?.first as? NSNumber)?.doubleValue ?? 0, -150, accuracy: 0.001)
    }

    func testNativeMediaTracksSwipeAcrossRenderAndSettle() throws {
        let source = """
        state items = []
        state dimmed = false
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    ZStack(alignment: .topLeading) {
                        Media("sample").frame(width: 30, height: 30).margin(leading: 120)
                            .id("media." + str(item.id)).opacity(dimmed ? 0.5 : 1)
                    }.frame(height: 62).fillWidth()
                        .reveal(trailing: [["id": "pin", "title": "Pin"]], trailingInset: 1, surface: "#e5e5ea") { }
                }
            }
        }
        """
        let (view, window, _) = try make(source: source, media: { _, _ in NativeMedia() })
        defer { window.close() }
        view.hostedViewsFollowScroll = true
        view.updateNow()
        let element = try XCTUnwrap(view.element(id: "media.1"))
        let native = try XCTUnwrap(view.nativeView(for: element))
        let rowLayer = try XCTUnwrap(row(view, 1))
        let baselineX = native.frame.minX

        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 92), direction: -1))
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertTrue(session.surface?.superlayer === rowLayer)
        XCTAssertEqual(session.size.width, rowLayer.bounds.width - 1)

        view.updateReveal(translation: -41, velocity: 0)
        XCTAssertEqual(native.frame.minX, baselineX - 41)
        view.runtime.set("dimmed", .bool(true))
        view.updateNow()
        XCTAssertEqual(native.frame.minX, baselineX - 41)

        view.endReveal(translation: -41, velocity: 0)
        Self.waitForSimulation()
        let nativeSettle = try XCTUnwrap(native.layer?.animation(forKey: "loom.reveal.nativePosition") as? CAKeyframeAnimation)
        let rowSettle = try XCTUnwrap(rowLayer.animation(forKey: "loom.reveal.transform") as? CAKeyframeAnimation)
        XCTAssertEqual(nativeSettle.duration, rowSettle.duration)
        XCTAssertEqual(nativeSettle.keyTimes, rowSettle.keyTimes)
        XCTAssertEqual(native.frame.minX, baselineX + rowLayer.transform.m41)
        XCTAssertEqual((nativeSettle.values?.first as? NSNumber)?.doubleValue ?? 0, -41 - rowLayer.transform.m41)

        view.closeReveal(animated: false)
        XCTAssertEqual(native.frame.minX, baselineX)
        XCTAssertNil(native.layer?.animation(forKey: "loom.reveal.nativePosition"))
    }

    func testOpenSwipeRefreshesActionVariantsAndResetsOnAChangedStructure() throws {
        let source = """
        state items = []
        state actions = []
        state disabled = false
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    Rect().frame(height: 62).fillWidth().disabled(disabled).reveal(trailing: actions) { }
                }
            }
        }
        """
        let (view, window, _) = try make(source: source)
        defer { window.close() }
        func updateAction(_ id: String, title: String, group: String, destructive: Bool = false) {
            view.runtime.set("actions", .list([.record([
                "id": .string(id), "title": .string(title), "animationGroup": .string(group),
                "destructive": .bool(destructive),
            ])]))
            view.updateNow()
        }
        updateAction("pin", title: "Pin", group: "pin")
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
        view.updateReveal(translation: -44, velocity: 0)
        view.endReveal(translation: -44, velocity: 0)
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertTrue(view.isRevealOpen)

        updateAction("unpin", title: "Unpin this conversation", group: "pin")
        XCTAssertTrue(view.revealSession === session)
        XCTAssertTrue(view.isRevealOpen)
        XCTAssertEqual(session.buttons.first?.option.id, "unpin")
        XCTAssertEqual(session.motion.body.target, session.motion.parameters.openDistance)

        updateAction("delete", title: "Delete", group: "delete", destructive: true)
        XCTAssertNil(view.revealSession)
        XCTAssertNil(session.container.superlayer)

        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
        view.runtime.set("disabled", .bool(true))
        view.updateNow()
        XCTAssertNil(view.revealSession)
        XCTAssertFalse(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
    }

    func testRubberBandBeyondConfirmationAndCommit() throws {
        let (view, window, box) = try make()
        defer { window.close() }
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
        let s = try XCTUnwrap(view.revealSession)
        let c = s.motion.parameters.confirmationDistance
        view.updateReveal(translation: -CGFloat(c - 10), velocity: 0)
        XCTAssertFalse(s.motion.isArmed)
        view.updateReveal(translation: -CGFloat(c + 100), velocity: 0)
        XCTAssertTrue(s.motion.isArmed)
        XCTAssertLessThan(s.motion.body.target, c + 100 + s.motion.parameters.armedDistance - c, "rubber band")
        view.endReveal(translation: -CGFloat(c + 100), velocity: 0)
        XCTAssertEqual(box.events.first?.0, "reveal")
        XCTAssertEqual(box.events.first?.1.last, .string("archive"))
        XCTAssertEqual(s.motion.state, .filling, "the archive action fills")
    }

    func testTapOnButtonAndCloseFreesLayers() throws {
        let (view, window, box) = try make()
        defer { window.close() }
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
        view.updateReveal(translation: -150, velocity: 0)
        view.endReveal(translation: -150, velocity: 0)
        let s = try XCTUnwrap(view.revealSession)
        Self.waitForSimulation()
        s.catchUp(to: CACurrentMediaTime() + 5)
        view.settleReveal(s, s.time)
        let pin = s.buttons[0]
        XCTAssertGreaterThan(pin.slot.opacity, 0.1)
        let p = view.content.convert(CGPoint(x: pin.slot.frame.midX, y: pin.slot.frame.midY), from: s.container)
        XCTAssertTrue(view.revealMouseDown(p))
        XCTAssertTrue(view.revealMouseUp(p))
        XCTAssertEqual(box.events.first?.1.last, .string("pin"))
        weak let container = s.container
        Self.waitForSimulation()
        s.catchUp(to: CACurrentMediaTime() + 5)
        view.settleReveal(s, s.time)
        XCTAssertNil(view.revealSession)
        XCTAssertNil(container?.superlayer)
    }

    func testSwipeSessionIsFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakSession: LoomSwipeSession?
        try autoreleasepool {
            let (view, window, _) = try make()
            XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
            view.updateReveal(translation: -100, velocity: 0)
            view.endReveal(translation: -100, velocity: 400)
            Self.waitForSimulation()
            weakSession = view.revealSession
            weakView = view
            window.contentView = nil
            window.close()
        }
        let deadline = Date().addingTimeInterval(5)
        while (weakView != nil || weakSession != nil) && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        XCTAssertNil(weakView, "LoomView with an open swipe leaked")
        XCTAssertNil(weakSession, "swipe session leaked")
    }

    func testSimulationCostIsSmall() throws {
        let (view, window, _) = try make()
        defer { window.close() }
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
        let t0 = CACurrentMediaTime()
        for i in 0..<100 { view.updateReveal(translation: -CGFloat(i * 3), velocity: 0) }
        let perEvent = (CACurrentMediaTime() - t0) / 100
        let t1 = CACurrentMediaTime()
        view.endReveal(translation: -300, velocity: 0)
        let settle = CACurrentMediaTime() - t1
        let t2 = CACurrentMediaTime()
        Self.waitForSimulation()
        print("swipe: deferred simulation \(String(format: "%.3f", (CACurrentMediaTime() - t2) * 1000)) ms")
        print("swipe: per drag event \(String(format: "%.3f", perEvent * 1000)) ms, settle \(String(format: "%.3f", settle * 1000)) ms")
        XCTAssertLessThan(settle, 0.05)
    }

    func testStreamingDragSetsPropertiesAndKeyframesOnlyWhenInputPauses() throws {
        let (view, window, _) = try make()
        defer { window.close() }
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
        let s = try XCTUnwrap(view.revealSession)
        func reveal() -> [CAAnimation] { s.buttons.flatMap { b in [b.slot, b.background, b.title, b.icon].compactMap { l in l.animationKeys()?.filter { $0.hasPrefix("loom.reveal.") }.compactMap { l.animation(forKey: $0) } } }.flatMap { $0 } }
        for i in 1...12 {
            view.updateReveal(translation: -CGFloat(i * 10), velocity: 0)
            XCTAssertTrue(reveal().isEmpty, "no keyframes while events stream")
            XCTAssertTrue(s.idlePending)
        }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, s.rest == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertNotNil(s.rest, "a pause hands the remaining motion to Core Animation")
        let animated = s.buttons.compactMap { $0.slot.animation(forKey: "loom.reveal.opacity") as? CAKeyframeAnimation }
        XCTAssertFalse(animated.isEmpty, "the buttons' springs run after the pause")
        for a in animated {
            XCTAssertEqual(a.values?.count, a.keyTimes?.count)
            XCTAssertLessThan(a.values?.count ?? 0, Int(a.duration * LoomSwipeSession.frameRate) + 1, "keyframes are decimated")
        }
        XCTAssertTrue(s.rest?.motion.isAtRest ?? false, "a pause simulates to rest")
        view.updateReveal(translation: -130, velocity: 0)
        XCTAssertTrue(reveal().isEmpty, "the next event takes the layers back from the keyframes")
        XCTAssertEqual(s.motion.state, .dragging)
    }

    func testStartingAnotherRowClosesTheOpenOneAnimated() throws {
        let (view, window, _) = try make()
        defer { window.close() }
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1))
        view.updateReveal(translation: -150, velocity: 0)
        view.endReveal(translation: -150, velocity: 0)
        let first = try XCTUnwrap(view.revealSession)
        Self.waitForSimulation()
        first.catchUp(to: CACurrentMediaTime() + 5)
        view.settleReveal(first, first.time)
        XCTAssertTrue(first.motion.isAtRest)
        let firstRow = try XCTUnwrap(first.row)
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 62 + 30), direction: -1))
        let second = try XCTUnwrap(view.revealSession)
        XCTAssertFalse(first === second)
        XCTAssertEqual(view.closingReveals.count, 1)
        XCTAssertNotNil(first.container.superlayer, "the open row closes with its animation instead of being removed")
        XCTAssertEqual(first.motion.body.target, 0)
        Self.waitForSimulation()
        let close = try XCTUnwrap(firstRow.animation(forKey: "loom.reveal.transform") as? CAKeyframeAnimation)
        XCTAssertGreaterThan(close.duration, 0.3)
        XCTAssertEqual(firstRow.transform.m41, 0, accuracy: 0.001, "the model is the closed state")
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: 200, y: 30), direction: -1), "swiping the closing row again takes it back")
        XCTAssertTrue(view.revealSession === first)
        XCTAssertEqual(view.closingReveals.count, 1)
        XCTAssertTrue(view.closingReveals.first === second)
        second.catchUp(to: CACurrentMediaTime() + 5)
        view.settleReveal(second, second.time)
        XCTAssertTrue(view.closingReveals.isEmpty, "a closed row is removed")
        XCTAssertNil(second.container.superlayer)
    }
}
