import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import XCTest

final class LazyRevealTests: XCTestCase {
    func testRevealUsesCurrentOrderAndIDWhenKeysRemainStable() throws {
        let document = try LoomCompiler.compile("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.key {
                    HStack {
                        Text("Row")
                        Spacer()
                        Rect().frame(width: 8, height: 8)
                    }.frame(height: 40).fillWidth().id(row.id)
                }
            }
        }
        """)
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 347, height: 400), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }

        func record(key: Int, id: String) -> Value {
            .record(["key": .int(key), "id": .string(id)])
        }

        view.runtime.rowHeightHint = { _, _ in 40 }
        var rows = (0..<640).map { record(key: $0, id: "row-\($0)") }
        view.runtime.set("rows", .list(rows))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())

        func miss(_ id: String) -> Bool {
            !view.reveal(id: id, animated: false, flash: false)
        }

        XCTAssertTrue(miss("absent-1"))
        XCTAssertTrue(miss("absent-2"))
        rows.swapAt(160, 512)
        view.runtime.set("rows", .list(rows))
        view.updateNow()
        XCTAssertNil(view.element(id: "row-160"))
        XCTAssertTrue(view.reveal(id: "row-160", animated: false, flash: false))
        XCTAssertEqual(scroll.scrollOffset.y, 512 * 40 - 180, accuracy: 0.5)

        XCTAssertTrue(miss("absent-3"))
        XCTAssertTrue(miss("absent-4"))
        rows[160] = record(key: 512, id: "updated-row")
        view.runtime.set("rows", .list(rows))
        view.updateNow()
        XCTAssertTrue(miss("row-512"))
        XCTAssertNil(view.element(id: "updated-row"))
        XCTAssertTrue(view.reveal(id: "updated-row", animated: false, flash: false))
        XCTAssertEqual(scroll.scrollOffset.y, 160 * 40 - 180, accuracy: 0.5)
        XCTAssertEqual(view.runtime.lazyForEaches.first?.rowCount, rows.count)
    }
}
