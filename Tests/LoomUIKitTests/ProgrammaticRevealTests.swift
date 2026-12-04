#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class ProgrammaticRevealTests: XCTestCase {
    private static let document = """
    state choices = 0
    VStack(spacing: 0) {
        Rect().fill(.card).frame(height: 62).fillWidth().id("row").accessibility("First row", role: "button")
            .reveal(trailing: [["id": "delete", "title": "Delete", "destructive": true], ["id": "pin", "title": "Pin"]]) { choices += 1 }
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
