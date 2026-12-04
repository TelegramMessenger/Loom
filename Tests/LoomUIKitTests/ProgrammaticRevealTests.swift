#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class ProgrammaticRevealTests: XCTestCase {
    private static let document = """
    state choices = 0
    state delivery = ""
    VStack(spacing: 0) {
        Rect().fill(.card).frame(height: 62).fillWidth().id("row").accessibility("First row", role: "button")
            .reveal(trailing: [["id": "delete", "title": "Delete", "destructive": true], ["id": "pin", "title": "Pin"]]) { choices += 1; delivery = source }
        Rect().fill(.card).frame(height: 62).fillWidth().id("other").accessibility("Second row", role: "button")
            .reveal(trailing: [["id": "hide", "title": "Hide"]]) { choices += 1 }
    }
    """

    func testOpeningSettlesDirectlyAndClosingAffectsOnlyTheChosenRow() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        var changes: [String?] = []
        view.onRevealChange = { changes.append($0) }
        XCTAssertFalse(view.setRevealOpened(id: "missing", side: .trailing))
        XCTAssertFalse(view.setRevealOpened(id: "row", side: .leading))
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing, animated: false))
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertEqual(session.motion.state, .open)
        XCTAssertEqual(session.motion.body.value, session.motion.parameters.openDistance)
        XCTAssertFalse(session.motion.isArmed)
        XCTAssertFalse(session.tracking)
        XCTAssertTrue(session.samples.isEmpty)
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing))
        XCTAssertTrue(view.revealSession === session)
        XCTAssertFalse(view.setRevealOpened(id: "other", side: nil, animated: false))
        XCTAssertTrue(view.setRevealOpened(id: "row", side: nil, animated: false))
        XCTAssertNil(view.revealSession)
        XCTAssertEqual(changes, ["row", nil])
        XCTAssertEqual(view.runtime.value(of: "choices")?.asInt, 0)
    }

    func testClosingAndReopeningCanReuseAnAnimatedSessionButCannotInterruptFill() throws {
        try XCTSkipIf(LoomDisplayOptions.reduceMotion)
        let host = try LoomHost(Self.document)
        let view = host.view
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing, animated: false))
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertTrue(view.setRevealOpened(id: "row", side: nil))
        XCTAssertEqual(session.motion.body.target, 0)
        XCTAssertFalse(session.motion.wantsOpen)
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing))
        XCTAssertTrue(view.revealSession === session)
        XCTAssertEqual(session.motion.body.target, session.motion.parameters.openDistance)
        XCTAssertFalse(session.motion.isArmed)
        view.fillReveal()
        XCTAssertFalse(view.setRevealOpened(id: "row", side: nil))
        XCTAssertFalse(view.setRevealOpened(id: "other", side: .trailing))
        XCTAssertTrue(view.revealSession === session)
        XCTAssertEqual(view.runtime.value(of: "choices")?.asInt, 0)
    }

    func testVoiceOverExposesOpenedOptionsAndUsesTheNormalActionPath() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let row = try XCTUnwrap(view.accessibilityElements?.compactMap { $0 as? LoomAccessibilityElement }.first { $0.accessibilityLabel == "First row" })
        XCTAssertNil(row.accessibilityCustomActions)
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing, animated: false))
        let actions = try XCTUnwrap(row.accessibilityCustomActions)
        XCTAssertEqual(actions.map(\.name), ["Delete", "Pin"])
        let remove = try XCTUnwrap(actions.first)
        XCTAssertEqual(remove.actionHandler?(remove), true)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "choices")?.asInt, 1)
        XCTAssertEqual(view.runtime.value(of: "delivery")?.asString, "accessibility")
        XCTAssertNil(row.accessibilityCustomActions)
        XCTAssertEqual(remove.actionHandler?(remove), false)
    }

    func testVoiceOverExposesAnInteractivelyOpenedReveal() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let element = try XCTUnwrap(view.element(id: "row"))
        let row = try XCTUnwrap(view.accessibilityElements?.compactMap { $0 as? LoomAccessibilityElement }.first { $0.accessibilityLabel == "First row" })
        XCTAssertTrue(view.beginReveal(at: CGPoint(x: view.rect(of: element).midX, y: view.rect(of: element).midY), direction: -1))
        XCTAssertNil(row.accessibilityCustomActions)
        view.updateReveal(translation: -60, velocity: -100)
        view.endReveal(translation: -60, velocity: -100)
        XCTAssertEqual(row.accessibilityCustomActions?.map(\.name), ["Delete", "Pin"])
    }

    func testSurfaceAndSeparatorsShareTheBakedTrackAndFillCanReset() throws {
        let host = try LoomHost("""
        state rowHeight = 62
        state delivery = ""
        VStack(spacing: 0) {
            Rect().fill(.card).frame(height: 1).fillWidth().id("above")
            ZStack(alignment: .bottom) {
                Rect().fill(.card).fillWidth()
                Rect().fill(.accent).frame(height: 1).fillWidth().id("separator")
            }.frame(height: rowHeight).fillWidth().background(.card).id("row")
                .reveal(style: "itemList", surface: .accent, separators: ["separator", "above"],
                    trailing: [["id": "hide", "title": "Hide", "actionPolicy": "fillThenReset"]]) {
                    delivery = source
                }
        }
        """)
        let view = host.view
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing, animated: false))
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertEqual(view.presentedRevealSurfaceOpacity(id: "row"), 1)
        let above = try XCTUnwrap(view.element(id: "above")?.renderObject as? CALayer)
        let separator = try XCTUnwrap(view.element(id: "separator")?.renderObject as? CALayer)
        let key = try XCTUnwrap(above.animationKeys()?.first { $0.hasPrefix("loom.reveal.separator.") })
        XCTAssertEqual((above.animation(forKey: key) as? CABasicAnimation)?.toValue as? Double, -1)
        XCTAssertEqual((separator.animation(forKey: key) as? CABasicAnimation)?.toValue as? Double, -1)

        view.closeReveal()
        if !LoomDisplayOptions.reduceMotion {
            session.renderNow(session.time)
            let surface = try XCTUnwrap(session.surface?.animation(forKey: "loom.reveal.opacity") as? CAKeyframeAnimation)
            let track = try XCTUnwrap(above.animation(forKey: key) as? CAKeyframeAnimation)
            XCTAssertEqual(track.keyTimes, surface.keyTimes)
            XCTAssertEqual(track.beginTime, surface.beginTime, accuracy: 0.0001)
            XCTAssertEqual(track.duration, surface.duration, accuracy: 0.0001)
        }

        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing, animated: false))
        let filling = try XCTUnwrap(view.revealSession)
        XCTAssertTrue(view.deliverReveal(filling, try XCTUnwrap(filling.options.first), source: .pill))
        filling.catchUp(to: filling.time + 5)
        view.restReveal(filling)
        XCTAssertNil(view.revealSession)
        XCTAssertNil(above.animation(forKey: key))
        XCTAssertEqual(view.runtime.value(of: "delivery")?.asString, "pill")

        try XCTSkipIf(LoomDisplayOptions.reduceMotion)
        XCTAssertTrue(view.setRevealOpened(id: "row", side: .trailing, animated: false))
        let invalidated = try XCTUnwrap(view.revealSession)
        XCTAssertTrue(view.deliverReveal(invalidated, try XCTUnwrap(invalidated.options.first), source: .pill))
        view.runtime.set("rowHeight", .int(90))
        view.updateNow()
        XCTAssertNil(view.revealSession)
        XCTAssertEqual(view.presentedRevealSurfaceOpacity(id: "row"), 0)
    }

    func testProgrammaticRevealFindsARealizedKeyedRowWithoutRealizingAnOffscreenRow() throws {
        let host = try LoomHost("""
        state items = []
        ScrollView {
            List {
                for item in items key item.id {
                    Rect().frame(height: 62).fillWidth().id(item.id)
                        .reveal(trailing: [["id": "pin", "title": "Pin"]]) { emit("choose", item.id) }
                }
            }
        }
        """, size: CGSize(width: 300, height: 180))
        let view = host.view
        view.runtime.set("items", .list((0..<100).map { .record(["id": .string("row-\($0)")]) }))
        view.updateNow()
        let row = try XCTUnwrap(view.element(id: "row-0"))
        XCTAssertTrue(view.setRevealOpened(id: "row-0", side: .trailing, animated: false))
        XCTAssertTrue(view.revealSession?.element === row)
        XCTAssertFalse(view.setRevealOpened(id: "row-99", side: .trailing, animated: false))
        XCTAssertNil(view.element(id: "row-99"))
        XCTAssertTrue(view.revealSession?.element === row)
    }
}
#endif
