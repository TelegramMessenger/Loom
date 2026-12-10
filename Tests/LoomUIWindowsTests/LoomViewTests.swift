import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomPlatform
@testable import LoomUI
@testable import LoomUICore

final class LoomViewTests: PixelTestCase {
    private var windows: [LoomWindow] = []

    override func tearDown() {
        for window in windows { window.contentView = nil }
        windows = []
        super.tearDown()
    }

    private func view(_ source: String) throws -> LoomView {
        let document = try LoomCompiler.compile(source, trust: .app)
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomView(document: document, frame: frame, trust: .app)
        let window = LoomWindow()
        window.contentView = view
        windows.append(window)
        return view
    }

    private func click(_ view: LoomView, _ point: CGPoint) {
        for type in [LoomInputEvent.EventType.leftMouseDown, .leftMouseUp] {
            let location = view.convert(point, to: nil)
            let event = LoomInputEvent(type: type, locationInWindow: location, timestamp: ProcessInfo.processInfo.systemUptime, window: view.window, clickCount: 1)
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
        view.updateNow()
    }

    func testAPageShowsItsStack() throws {
        let view = try view("""
        VStack(spacing: 0) {
            VStack { }.frame(width: 200, height: 50).background("#FF0000")
            VStack { }.frame(width: 200, height: 30).background("#00FF00")
            Spacer()
        }
        """)
        let image = try render { $0.addSublayer(view.layer!) }
        assertSpan(image.column(100, "R"), 0...49)
        assertSpan(image.column(100, "G"), 50...79)
        assertSpan(image.row(20, "R"), 0...199)
    }

    func testTextIsDrawnWhereItIsLaidOut() throws {
        let view = try view("""
        VStack(spacing: 0, alignment: .leading) {
            Text("Hello").font(size: 40).foreground("#00FF00")
            Spacer()
        }
        """)
        let image = try render { $0.addSublayer(view.layer!) }
        let drawn = (0..<60).filter { image.row($0, "G") != nil }
        XCTAssertFalse(drawn.isEmpty)
        XCTAssertNil((80..<200).first { image.row($0, "G") != nil })
    }

    func testAFieldsTextStandsUpright() throws {
        let view = try view("""
        state name = "____"
        VStack(spacing: 0, alignment: .leading) {
            TextField("", text: $name).font(size: 40).foreground("#00FF00").frame(width: 200, height: 60)
            Spacer()
        }
        """)
        let image = try render { $0.addSublayer(view.layer!) }
        let drawn = (0..<60).filter { image.row($0, "G") != nil }
        XCTAssertFalse(drawn.isEmpty)
        XCTAssertGreaterThan(drawn.first ?? 0, 35)
    }

    func testAButtonTakesItsClick() throws {
        let view = try view("""
        state on = false
        VStack(spacing: 0) {
            VStack { }.frame(width: 200, height: 50).background(on ? "#00FF00" : "#FF0000").onTap { on = !on }
            Spacer()
        }
        """)
        let image = try render { $0.addSublayer(view.layer!) } then: { [unowned self] _ in
            click(view, CGPoint(x: 100, y: 20))
        }
        assertSpan(image.column(100, "G"), 0...49)
        XCTAssertNil(image.column(100, "R"))
    }
}
