#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class TouchRevealProfileTests: XCTestCase {
    func testItemListLeadingInsetMovesThePillAndItsHitTarget() throws {
        let host = try LoomHost("""
        state selected = ""
        VStack {
            Rect().fill(.card).frame(width: 402, height: 62).id("row")
                .reveal(style: "itemList", leadingInset: 24, trailingInset: 12,
                    leading: [["id": "pin", "title": "Pin"]], trailing: [["id": "hide", "title": "Hide"]]) {
                    selected = action
                }
        }
        """, size: CGSize(width: 402, height: 400))
        let view = host.view
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing, animated: false))
        XCTAssertEqual(view.revealSession?.motion.parameters.openDistance, 92)
        XCTAssertTrue(view.setRevealOpened(id: "row", side: nil, animated: false))
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .leading, animated: false))
        let session = try XCTUnwrap(view.revealSession)
        let frame = session.frame(session.motion)
        let pill = try XCTUnwrap(frame.buttons.first)
        XCTAssertEqual(frame.offset, 104)
        XCTAssertEqual(pill.slot.minX + pill.background.minX, 34, accuracy: 1 / session.scale)

        let gutter = session.container.convert(CGPoint(x: 16, y: pill.background.midY), to: view.content)
        _ = view.revealMouseDown(gutter)
        XCTAssertNil(session.pressed)
        XCTAssertFalse(view.revealMouseUp(gutter))
        XCTAssertEqual(view.runtime.value(of: "selected")?.asString, "")

        XCTAssertTrue(view.setRevealOpened(id: "row", side: .leading, animated: false))
        let open = try XCTUnwrap(view.revealSession)
        let point = CGPoint(x: pill.slot.minX + pill.background.midX, y: pill.background.midY)
        let hit = open.container.convert(point, to: view.content)
        XCTAssertTrue(view.revealMouseDown(hit))
        XCTAssertEqual(open.pressed, 0)
        XCTAssertTrue(view.revealMouseUp(hit))
        XCTAssertEqual(view.runtime.value(of: "selected")?.asString, "pin")
    }

    func testLeadingInsetIsClampedForItemListAndIgnoredByTheDefaultStyle() throws {
        for (style, inset) in [("itemList", -24), ("", 24)] {
            let host = try LoomHost("""
            VStack {
                Rect().fill(.card).frame(width: 402, height: 62).id("row")
                    .reveal(style: "\(style)", leadingInset: \(inset), leading: [["id": "pin", "title": "Pin"]]) { }
            }
            """, size: CGSize(width: 402, height: 400))
            XCTAssertTrue(host.view.setRevealOpened(id: "row", side: .leading, animated: false))
            let session = try XCTUnwrap(host.view.revealSession)
            XCTAssertEqual(session.motion.parameters.sideInset, 0)
            let frame = session.frame(session.motion)
            let pill = try XCTUnwrap(frame.buttons.first)
            XCTAssertEqual(pill.slot.minX + pill.background.minX, session.metrics.edgeInset, accuracy: 1 / session.scale)
        }
    }

    func testTrailingNewsRevealWithDefaultStyleAndBlendedVerticalScroll() throws {
        try checkNewsReveal(style: "")
    }

    func testTrailingNewsRevealWithItemListStyleAndBlendedVerticalScroll() throws {
        try checkNewsReveal(style: "style: \"itemList\",")
    }

    private func checkNewsReveal(style: String) throws {
        let host = try LoomHost("""
        state page = 1
        state edge = 67
        Pager(selection: $page) {
            Rect().frame(width: 402, height: 500)
            ScrollView {
                VStack(spacing: 0) {
                    Rect().frame(width: 402, height: 408)
                    ZStack {
                        Text("A compact post without a thumbnail").fillWidth()
                    }.background(.background, opacity: 0).pressColor("#999999")
                        .frame(width: 402, height: 58).id("row")
                        .onTap { }.onLongPress { }.onMenu { }
                        .reveal(\(style) leading: [["id": "interesting", "title": "Interesting", "icon": "thumbUp"]],
                            trailing: [["id": "notInterested", "title": "Not interested", "icon": "thumbDown"]], edge: edge) { }
                    Rect().frame(width: 402, height: 900)
                }
            }.frame(width: 402, height: 500).elastic("both").id("news-scroll")
        }.frame(width: 402, height: 500)
        """, size: CGSize(width: 402, height: 500))
        let view = host.view
        view.touchScrollConfiguration = { $0.style.id == "news-scroll" ? LoomTouchScrollConfiguration(usesScrollViewVelocityBlend: true) : nil }
        view.touchPressDelay = 0.08
        view.revealScrollInverted = { true }
        view.makeRevealIcon = { _, _, _, _ in
            LoomRevealIcon(layer: CALayer(), size: CGSize(width: 22, height: 22), verticalOffset: 0, setPlaying: { _ in })
        }
        XCTAssertFalse(view.revealPanClaimsDescendants)
        let row = try XCTUnwrap(view.element(id: "row"))
        let scroll = try XCTUnwrap(view.element(id: "news-scroll"))
        let start = CGPoint(x: 385, y: view.rect(of: row).minY + 12)
        let pan = ScriptedPan()
        pan.physicalOrigin = start
        pan.start = view.convert(start, to: nil)
        pan.travel = CGPoint(x: 3, y: -9)
        pan.scrollViewSpeed = CGPoint(x: 30, y: -90)
        pan.state = .began
        XCTAssertTrue(view.takesPan(pan))
        view.panned(pan)
        XCTAssertFalse(view.touchScrollPanOwnsScroll)
        XCTAssertNil(view.revealSession)

        pan.start.x += pan.travel.x
        pan.start.y += pan.travel.y
        pan.travel = CGPoint(x: -138, y: 9)
        pan.scrollViewSpeed = CGPoint(x: -690, y: 45)
        pan.itemListSpeed = -690
        pan.state = .changed
        view.panned(pan)
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertEqual(session.options.map(\.id), ["notInterested"])
        XCTAssertLessThan((row.renderObject as? CALayer)?.transform.m41 ?? 0, 0)
        XCTAssertFalse(view.paging.isPaging)
        XCTAssertEqual(scroll.scrollOffset.y, 0)

        pan.start.x += pan.travel.x
        pan.start.y += pan.travel.y
        pan.travel = .zero
        pan.state = .ended
        view.panned(pan)
        XCTAssertTrue(view.isRevealOpen)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1)

        let middle = CGPoint(x: 250, y: start.y)
        if !style.isEmpty {
            let closing = ScriptedPan()
            closing.physicalOrigin = middle
            closing.start = view.convert(middle, to: nil)
            closing.travel.x = 35
            closing.state = .began
            view.panned(closing)
            XCTAssertTrue(view.revealSession === session)
            XCTAssertTrue(session.tracking)
            closing.start.x += closing.travel.x
            closing.travel.x = 100
            closing.state = .changed
            view.panned(closing)
            XCTAssertFalse(view.paging.isPaging)
            closing.start.x += closing.travel.x
            closing.travel = .zero
            closing.state = .ended
            view.panned(closing)
            XCTAssertFalse(view.isRevealOpen)
        }
        if view.revealSession != nil {
            XCTAssertTrue(view.setRevealOpened(id: "row", side: nil, animated: false))
        }
        let pager = try XCTUnwrap(view.pager(at: middle))
        XCTAssertTrue(view.canBeginPaging(pager, towards: 117, at: middle))
        XCTAssertFalse(view.canBeginPaging(pager, towards: 117, at: start))
        let reverse = ScriptedPan()
        reverse.physicalOrigin = middle
        reverse.start = view.convert(middle, to: nil)
        reverse.travel.x = 18
        reverse.state = .began
        view.panned(reverse)
        reverse.start.x += reverse.travel.x
        reverse.travel.x = 117
        reverse.state = .changed
        view.panned(reverse)
        XCTAssertNil(view.revealSession)
        XCTAssertTrue(view.paging.isPaging)
        reverse.travel = .zero
        reverse.state = .cancelled
        view.panned(reverse)
    }

    func testItemListVelocityFitsUnevenSamplesWithinEightyMilliseconds() {
        let start = 1_000.0
        var velocity = LoomItemListRevealVelocity(x: 500, time: start)
        velocity.sample(x: 390, time: start + 0.020)
        velocity.sample(x: 380, time: start + 0.040)
        velocity.sample(x: 365, time: start + 0.070)
        velocity.sample(x: 354, time: start + 0.092)
        XCTAssertEqual(velocity.value, -500, accuracy: 0.5)
        velocity.sample(x: 354, time: start + 0.200)
        velocity.sample(x: 353, time: start + 0.2001)
        XCTAssertEqual(velocity.value, -500, accuracy: 0.5)
    }

    func testItemListLiftUsesFittedVelocityWhenUIKitVelocityPointsTheOtherWay() throws {
        let host = try LoomHost("""
        VStack {
            Rect().fill(.card).frame(width: 402, height: 62).id("row")
                .reveal(style: "itemList", edge: 60, trailing: [["id": "hide", "title": "Hide"]]) { }
        }
        """, size: CGSize(width: 402, height: 400))
        let view = host.view
        view.revealScrollInverted = { true }
        let row = try host.frame(of: "row")
        let start = CGPoint(x: 385, y: row.midY)
        let pan = ScriptedPan()
        pan.physicalOrigin = start
        pan.start = view.convert(start, to: nil)
        pan.travel.x = -18
        pan.state = .began
        view.panned(pan)
        pan.start.x += pan.travel.x
        pan.travel.x = -25
        pan.state = .changed
        view.panned(pan)
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertEqual(session.lastTranslation, -18)
        XCTAssertLessThan(abs(Double(session.lastTranslation)), session.motion.parameters.openDistance / 2)

        var velocity = LoomItemListRevealVelocity(x: start.x, time: 0)
        velocity.sample(x: start.x - 18, time: 0.04)
        velocity.sample(x: start.x - 43, time: 0.08)
        pan.itemListSpeed = velocity.value
        pan.speed.x = 250
        pan.start.x += pan.travel.x
        pan.travel = .zero
        pan.state = .ended
        view.panned(pan)
        XCTAssertEqual(session.motion.body.target, session.motion.parameters.openDistance)
        XCTAssertTrue(view.isRevealOpen)
    }

    func testVerticalPanWithinItemListHysteresisScrollsAtRecognition() throws {
        let host = try LoomHost("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().fill(.card).frame(width: 402, height: 62).id("row")
                    .reveal(style: "itemList", edge: 60, trailing: [["id": "hide", "title": "Hide"]]) { }
                Rect().frame(width: 402, height: 900)
            }
        }.frame(width: 402, height: 400).id("scroll")
        """, size: CGSize(width: 402, height: 400))
        let view = host.view
        view.touchScrollConfiguration = { $0.style.id == "scroll" ? LoomTouchScrollConfiguration() : nil }
        let row = try host.frame(of: "row")
        let start = CGPoint(x: 385, y: row.midY)
        XCTAssertTrue(view.itemListReveal(at: start))
        let pan = ScriptedPan()
        pan.physicalOrigin = start
        pan.start = view.convert(start, to: nil)
        pan.travel = CGPoint(x: -9, y: -18)
        pan.state = .began
        XCTAssertTrue(view.takesPan(pan))
        view.panned(pan)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        XCTAssertEqual(scroll.scrollOffset.y, 8, accuracy: 0.001)
        XCTAssertNil(view.revealSession)
        pan.start.y += pan.travel.y
        pan.travel = .zero
        pan.state = .cancelled
        view.panned(pan)
    }

    func testVoiceOverExposesFullItemListTitlesEvenWhenCaptionsTruncate() throws {
        let longTitle = "Show more stories like this one in my news feed"
        let shortTitle = "Hide"
        let host = try LoomHost("""
        VStack {
            Rect().fill(.card).frame(width: 402, height: 58).id("row").accessibility("News story", role: "button")
                .reveal(style: "itemList", trailing: [["id": "more", "title": "\(longTitle)", "icon": "thumbUp"],
                    ["id": "hide", "title": "\(shortTitle)", "icon": "thumbDown"]]) { }
        }
        """, size: CGSize(width: 402, height: 400))
        let view = host.view
        view.makeRevealIcon = { _, _, _, _ in
            LoomRevealIcon(layer: CALayer(), size: CGSize(width: 22, height: 22), verticalOffset: 0, setPlaying: { _ in })
        }
        let row = try XCTUnwrap(view.accessibilityElements?.compactMap { $0 as? LoomAccessibilityElement }
            .first { $0.accessibilityLabel == "News story" })
        XCTAssertNil(row.accessibilityCustomActions)
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing, animated: false))
        let session = try XCTUnwrap(view.revealSession)
        let button = try XCTUnwrap(session.buttons.first)
        XCTAssertFalse(button.displaysTitleInsidePill)
        let fullWidth = LoomSwipeButton.titleImage(longTitle, font: .systemFont(ofSize: 11, weight: .regular),
                                                  color: button.option.textColor, scale: session.scale).1.width
        XCTAssertLessThan(button.titleSize.width, fullWidth)
        XCTAssertEqual(row.accessibilityCustomActions?.map(\.name), [longTitle, shortTitle])
    }

    func testItemListIconCaptionRevealsOnBothSidesAtBothRowHeights() throws {
        for height in [58, 98] {
            for leading in [true, false] {
                let host = try LoomHost("""
                VStack(spacing: 0) {
                    Rect().fill(.card).frame(width: 402, height: \(height)).id("row")
                        .reveal(style: "itemList", edge: 60,
                            leading: [["id": "interesting", "title": "Interesting", "icon": "thumbUp"]],
                            trailing: [["id": "notInterested", "title": "Not interested", "icon": "thumbDown"]]) { }
                }
                """, size: CGSize(width: 402, height: 400))
                let view = host.view
                view.revealScrollInverted = { true }
                var caps: [String: CGFloat] = [:]
                view.makeRevealIcon = { id, _, cap, _ in
                    caps[id] = cap
                    return LoomRevealIcon(layer: CALayer(), size: CGSize(width: 22, height: 22), verticalOffset: 0, setPlaying: { _ in })
                }
                let row = try XCTUnwrap(view.element(id: "row"))
                let rect = view.rect(of: row)
                let start = CGPoint(x: leading ? rect.minX + 17 : rect.maxX - 17, y: rect.midY)
                let direction: CGFloat = leading ? 1 : -1
                let pan = ScriptedPan()
                pan.physicalOrigin = start
                pan.start = view.convert(start, to: nil)
                pan.travel.x = 18 * direction
                pan.state = .began
                XCTAssertTrue(view.takesPan(pan))
                view.panned(pan)
                pan.start.x += pan.travel.x
                pan.travel.x = 98 * direction
                pan.state = .changed
                view.panned(pan)
                pan.start.x += pan.travel.x
                pan.travel = .zero
                pan.state = .ended
                view.panned(pan)

                let session = try XCTUnwrap(view.revealSession)
                XCTAssertEqual(session.size.height, CGFloat(height))
                let compact = height == 58
                XCTAssertEqual(caps[leading ? "interesting" : "notInterested"], compact ? 24 : 40)
                var motion = session.motion
                motion.snapToTargets()
                let frame = session.frame(motion)
                let button = try XCTUnwrap(frame.buttons.first)
                XCTAssertEqual(frame.offset, (compact ? 80 : 70) * direction)
                XCTAssertEqual(button.background.size, compact ? CGSize(width: 60, height: 32) : CGSize(width: 50, height: 50))
                XCTAssertEqual(button.radius, compact ? 16 : 25)
                XCTAssertEqual(button.title.minY - button.background.maxY, 4, accuracy: 1 / session.scale)
                XCTAssertEqual(button.icon.size, CGSize(width: 22, height: 22))
                XCTAssertEqual(button.icon.midX, button.background.width / 2, accuracy: 1 / session.scale)
                XCTAssertEqual(button.icon.midY, button.background.height / 2, accuracy: 1 / session.scale)
                XCTAssertTrue(view.setRevealOpened(id: "row", side: nil, animated: false))
                XCTAssertEqual((row.renderObject as? CALayer)?.transform.m41, 0)
            }
        }
    }

    func testItemListPanCancelsThePressedRowAndUsesThePhysicalHysteresis() throws {
        let host = try LoomHost("""
        state highlighted = false
        state taps = 0
        VStack(spacing: 0) {
            Rect().fill(.card).frame(width: 402, height: 62).pressColor("#999999").id("row")
                .onPress { highlighted = pressed }.onTap { taps += 1 }
                .reveal(style: "itemList", pillMinWidth: 60, pillHeight: 32, pillFontSize: 13,
                    pillCornerRadius: 16, pillMargin: 10, trailing: [["id": "delete", "title": "Delete", "destructive": true]]) { }
        }
        """, size: CGSize(width: 402, height: 400))
        let view = host.view
        view.touchPressDelay = 0
        view.revealScrollInverted = { true }
        let row = try host.frame(of: "row")
        let start = CGPoint(x: 385, y: row.midY)
        view.touchPressBegan(host.event(.leftMouseDown, at: start))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "highlighted"), .bool(true))
        XCTAssertEqual(view.pressed?.style.id, "row")

        let pan = ScriptedPan()
        pan.physicalOrigin = start
        pan.start = view.convert(start, to: nil)
        pan.travel.x = -18
        pan.state = .began
        XCTAssertTrue(view.takesPan(pan))
        view.panned(pan)
        view.updateNow()
        XCTAssertNil(view.pressed)
        XCTAssertEqual(view.runtime.value(of: "highlighted"), .bool(false))
        XCTAssertNil(view.revealSession)
        XCTAssertEqual((view.element(id: "row")?.renderObject as? CALayer)?.transform.m41, 0)

        pan.start.x += pan.travel.x
        pan.travel.x = -117
        pan.state = .changed
        view.panned(pan)
        let session = try XCTUnwrap(view.revealSession)
        let frame = session.frame(session.motion)
        let pill = try XCTUnwrap(frame.buttons.first)
        XCTAssertEqual(frame.offset, -110)
        XCTAssertEqual(pill.background.size, CGSize(width: 60, height: 32), "(pill.background)")
        XCTAssertEqual(pill.radius, 16)
        XCTAssertEqual(frame.strip.maxX - (frame.strip.minX + pill.slot.minX + pill.background.maxX), 10, accuracy: 0.5)

        pan.start.x += pan.travel.x
        pan.travel = .zero
        pan.state = .ended
        view.panned(pan)
        XCTAssertEqual(session.motion.body.target, 80)
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)
    }
}
#endif
