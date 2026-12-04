#if os(iOS)
import LoomPlatform
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import LoomCore
@testable import LoomUI

final class DragTrackingTests: XCTestCase {
    private final class ScriptedPan: UIPanGestureRecognizer {
        var start = CGPoint.zero
        var travel = CGPoint.zero

        override func location(in view: UIView?) -> CGPoint { CGPoint(x: start.x + travel.x, y: start.y + travel.y) }
        override func translation(in view: UIView?) -> CGPoint { travel }
    }

    private static let document = """
    state color = "#2481cc"
    ScrollView {
        VStack(spacing: 0) {
            ColorPicker(color: color).frame(width: 300, height: 200).id("picker").onChange { color = newValue }
            Rect().frame(width: 300, height: 2000).background("#eeeeee").id("filler")
        }
    }
    """

    private func picker(in host: LoomHost) throws -> LoomColorPickerView {
        let element = try XCTUnwrap(host.view.element(id: "picker"))
        return try XCTUnwrap((host.view.nativeControl(for: element) as? LoomColorPickerControl)?.picker)
    }

    func testTheScrollPanDoesNotReceiveTouchesOnAPickerInAScrollView() throws {
        let host = try LoomHost(Self.document, trust: .app)
        let picker = try picker(in: host)
        XCTAssertTrue(host.view.scrollPan.delegate === host.view)
        let frame = try host.frame(of: "picker")
        let p = CGPoint(x: frame.midX, y: frame.midY)
        let pan = ScriptedPan()
        pan.start = p
        pan.travel = CGPoint(x: 0, y: -60)
        XCTAssertTrue(host.view.takesPan(pan), "a vertical drag starting here is in a scroll element")
        let hit = host.view.hitTest(p, with: nil)
        XCTAssertTrue(hit === picker)
        XCTAssertTrue(host.view.nativeTracksDrag(from: hit, at: host.view.convert(p, to: nil)))
    }

    func testTheScrollPanStillReceivesTouchesOnTheDocument() throws {
        let host = try LoomHost(Self.document, trust: .app)
        let filler = try host.frame(of: "filler")
        let p = CGPoint(x: filler.midX, y: filler.minY + 50)
        let hit = host.view.hitTest(p, with: nil)
        XCTAssertTrue(hit === host.view)
        XCTAssertFalse(host.view.nativeTracksDrag(from: hit, at: host.view.convert(p, to: nil)))
    }

    func testAMagnifierTracksDragsOnlyWhileZoomed() throws {
        let host = try LoomHost(Self.document, trust: .app)
        let content = UIView()
        let magnifier = LoomMagnifyView(content, contentSize: CGSize(width: 200, height: 100))
        magnifier.frame = CGRect(x: 50, y: 250, width: 200, height: 100)
        host.view.addSubview(magnifier)
        let p = CGPoint(x: 150, y: 300)
        let hit = host.view.hitTest(p, with: nil)
        XCTAssertTrue(hit === content)
        XCTAssertFalse(host.view.nativeTracksDrag(from: hit, at: host.view.convert(p, to: nil)))
        magnifier.add(magnify: 1, for: CGPoint(x: 100, y: 50))
        XCTAssertTrue(host.view.nativeTracksDrag(from: host.view.hitTest(p, with: nil), at: host.view.convert(p, to: nil)))
    }
}
#endif
