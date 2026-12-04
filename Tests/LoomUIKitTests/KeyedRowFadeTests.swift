#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class KeyedRowFadeTests: XCTestCase {
    func testFillAndPassiveMediaLeaveOnTheSameKeyedGhost() throws {
        let host = try LoomHost(#"""
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    ZStack {
                        Media(item.id).frame(width: 20, height: 20).id("media-\(item.id)")
                    }.fillWidth().frame(height: 60).background(.card).clip().id(item.id)
                        .reveal(style: "itemList", surface: .accent,
                            trailing: [["id": "remove", "title": "Remove", "actionPolicy": "fillUntilRemoval"]]) {}
                }
            }.id("rows")
        }
        """#, size: CGSize(width: 300, height: 250))
        let view = host.view
        view.structuralRowFadeListIDs = ["rows"]
        view.media = { _, _ in PassiveMedia() }
        func rows(_ ids: [String]) -> Value { .list(ids.map { .record(["id": .string($0)]) }) }
        view.runtime.set("items", rows(["a", "b", "c", "d", "e", "f"]))
        view.updateNow()
        XCTAssertTrue(view.setRevealOpened(id: "b", side: .trailing, animated: false))
        let session = try XCTUnwrap(view.revealSession)
        let body = try XCTUnwrap(session.row)
        let surface = try XCTUnwrap(session.surface)
        let mediaElement = try XCTUnwrap(view.element(id: "media-b"))
        let media = try XCTUnwrap(view.nativeControl(for: mediaElement)?.view)
        let option = try XCTUnwrap(session.options.first)
        XCTAssertTrue(view.deliverReveal(session, option, source: .pill))
        let authored = LoomCurve.timed(.bezier(0.38, 0.70, 0.125, 1), duration: 0.4, delay: 0)
        view.runtime.animateNextFlush(0.4, curve: authored)
        view.runtime.set("items", rows(["a", "new", "c", "d", "e", "f"]))
        view.updateNow()
        XCTAssertNil(view.revealSession)
        XCTAssertNil(view.element(id: "b"))
        XCTAssertNotNil(media.superview as? LoomPresentationHost)
        let ghost = try XCTUnwrap(view.keyedRowGhosts.first)
        XCTAssertTrue(Renderer.reaches(body, ghost.layer))
        XCTAssertTrue(Renderer.reaches(surface, ghost.layer))
        let incoming = try XCTUnwrap(view.element(id: "new")?.renderObject as? CALayer)
        let fade = try XCTUnwrap(incoming.animation(forKey: LoomKeyedRowGhost.entranceKey) as? CABasicAnimation)
        let timing = try XCTUnwrap(fade.timingFunction)
        var controlPoint = [Float](repeating: 0, count: 2)
        timing.getControlPoint(at: 1, values: &controlPoint)
        XCTAssertEqual(controlPoint, [0.38, 0.70])
        timing.getControlPoint(at: 2, values: &controlPoint)
        XCTAssertEqual(controlPoint, [0.125, 1])
    }

    private final class PassiveMedia: LoomNativeControl {
        let view = UIView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }
}
#endif
