#if DEBUG && os(macOS)
import AppKit
@testable import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class RustPageChangeTests: XCTestCase {
    private func makeHostedView(_ source: String, state: [String: Value], size: CGSize) throws -> (LoomView, NSWindow) {
        let view = LoomView(document: try LoomCompiler.compile(source), theme: .light, initialState: state, frame: CGRect(origin: .zero, size: size), trust: .app, rendersInitially: false)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view; window.orderFrontRegardless()
        view.updateNow(); flush(view)
        return (view, window)
    }

    private func flush(_ view: LoomView) { view.layer?.sublayers?.forEach { $0.layoutIfNeeded() }; CATransaction.flush() }
    private func firstScroll(in root: Element) -> Element? { root.kind == .scroll ? root : root.children.lazy.compactMap(firstScroll(in:)).first }
    private func realizedCount(in view: LoomView) -> Int { view.runtime.lazyForEaches.reduce(0) { $0 + ($1.lazyRows?.compactMap { $0 }.count ?? 0) } }

    private func withRustUI(_ body: () throws -> Void) rethrows {
        let wasOn = LoomRustPage.isOn, oldUI = getenv("TG_RUST_UI").map { String(cString: $0) }
        setenv("TG_RUST_UI", "1", 1); LoomRustPage.isOn = true
        defer { LoomRustPage.isOn = wasOn; if let oldUI { setenv("TG_RUST_UI", oldUI, 1) } else { unsetenv("TG_RUST_UI") } }
        try body()
    }

    func testDeferredSwiftLayoutSupportsClickAccessibilityAndText() throws {
        try withRustUI {
            let items = Value.list((0 ..< 120).map { .record(["id": .int($0), "body": .string("row \($0) " + String(repeating: "word ", count: 1 + ($0 % 5) * 6))]) })
            let src = "state rows = []\nstate picked = -1\nScrollView { List(spacing: 4) { for item in rows key item.id { HStack { Text(item.body).id(\"t\\(item.id)\") }.padding(8).fillWidth().onTap { picked = item.id }.id(\"r\\(item.id)\") } } }"
            let (view, window) = try makeHostedView(src, state: ["rows": items], size: CGSize(width: 300, height: 240))
            defer { window.close() }
            XCTAssertEqual(view.rustPage?.isLive, true); XCTAssertTrue(view.rustDeferredLayout); XCTAssertEqual(realizedCount(in: view), 0)
            let scroll = try XCTUnwrap(firstScroll(in: view.runtime.root))
            view.scroll(scroll, toOffset: 1600, animated: false); flush(view)
            _ = view.runtime.applyListOps("rows", [.patch(key: .int(5), fields: ["body": .string("updated 5")], at: 5)])
            view.updateNow(); flush(view)
            XCTAssertTrue(view.rustDeferredLayout); XCTAssertEqual(realizedCount(in: view), 0)
            let shown = try XCTUnwrap(view.rustPage?.firstVisibleRow()); XCTAssertGreaterThan(shown.index, 10)
            let location = view.convert(CGPoint(x: 150, y: shown.place + 14), to: nil)
            let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: location, modifierFlags: [], timestamp: 1.05, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
            view.mouseDown(with: down); view.mouseUp(with: up)
            XCTAssertEqual(view.runtime.value(of: "picked"), .int(shown.index))
            view.scroll(scroll, toOffset: 2400, animated: false); flush(view); XCTAssertTrue(view.rustDeferredLayout)
            let shownForText = try XCTUnwrap(view.rustPage?.firstVisibleRow())
            let textEl = try XCTUnwrap(view.element(id: "t\(shownForText.index)"))
            XCTAssertTrue((view.laidText(of: textEl) as String?)?.hasPrefix("row \(shownForText.index) ") == true)
            view.scroll(scroll, toOffset: 800, animated: false); flush(view); XCTAssertTrue(view.rustDeferredLayout)
            let shownForAx = try XCTUnwrap(view.rustPage?.firstVisibleRow())
            func labels(_ items: [Any]) -> [String] { items.flatMap { ($0 as? NSAccessibilityElement).map { [$0.accessibilityLabel(), $0.accessibilityValue() as? String].compactMap { $0 } + labels($0.accessibilityChildren() ?? []) } ?? [] } }
            XCTAssertTrue(labels(view.accessibilityChildren() ?? []).contains { $0.hasPrefix("row \(shownForAx.index) ") })
        }
    }

    func testRevealByIdLandsRustOnSameRowAsSwift() throws {
        try withRustUI {
            let source = "state messages = []\nScrollView(anchor: .bottom) { List(spacing: 4) { for m in messages key m.id { VStack { Text(m.body) }.padding(8).fillWidth().id(\"m\\(m.id)\") } } }"
            let messages = Value.list((1 ... 300).map { .record(["id": .int($0), "body": .string("msg \($0) " + String(repeating: "lorem ipsum ", count: 1 + ($0 * 7 % 11)))]) })
            let size = CGSize(width: 340, height: 360)
            LoomRustPage.isOn = false
            let (swiftView, swiftWindow) = try makeHostedView(source, state: ["messages": messages], size: size)
            defer { swiftWindow.close() }
            LoomRustPage.isOn = true
            let (rustView, rustWindow) = try makeHostedView(source, state: ["messages": messages], size: size)
            defer { rustWindow.close() }
            XCTAssertEqual(rustView.rustPage?.isLive, true)
            for target in [15, 150, 260, 42] {
                let id = "m\(target)"
                XCTAssertTrue(swiftView.reveal(id: id, animated: false, flash: false)); XCTAssertTrue(rustView.reveal(id: id, animated: false, flash: false)); flush(rustView)
                XCTAssertEqual(rustView.rect(of: try XCTUnwrap(rustView.element(id: id))).minY, swiftView.rect(of: try XCTUnwrap(swiftView.element(id: id))).minY, accuracy: 2.0, "target \(id) Y mismatch")
                let rustFirst = try XCTUnwrap(rustView.rustPage?.firstVisibleRow())
                XCTAssertEqual(rustFirst.place, swiftView.rect(of: try XCTUnwrap(swiftView.element(id: "m\(rustFirst.index + 1)"))).minY, accuracy: 2.0, "first visible row mismatch after reveal(\(id))")
            }
        }
    }

    private func apply(_ changes: [Value], to old: Value) throws -> (value: Value, rows: Int) {
        var result = old, rows = 0
        for change in changes {
            let parts = try XCTUnwrap(change.asList)
            if parts[0] == .int(0) {
                result = parts[2]
                continue
            }
            var list: [Value]
            if case let .string(field) = parts[2], case let .record(record) = result { list = try XCTUnwrap(record[field]?.asList) } else { list = try XCTUnwrap(result.asList) }
            for operation in try XCTUnwrap(parts[4].asList) {
                guard let parts = operation.asList, case let .int(at) = parts[1], case let .int(count) = parts[2], let added = parts[3].asList else { return (.null, 0) }
                list.replaceSubrange(Int(at) ..< Int(at + count), with: added)
                rows += added.count
            }
            if case let .string(field) = parts[2], case let .record(record) = result {
                result = .record(LoomRecord(pairs: zip(record.keys, record.values).map { ($0, $0 == field ? .list(list) : $1) }))
            } else { result = .list(list) }
        }
        return (result, rows)
    }

    private func rows(_ ids: [Int]) -> Value { .list(ids.map { .record(["id": .int($0), "title": .string("row \($0)")]) }) }

    func testOnlyChangedRowsAreSent() throws {
        let old = rows(Array(0 ..< 300))
        for (ids, most) in [([0, 1, 900] + Array(3 ..< 300), 1), (Array(-1 ..< 300), 1), (Array(0 ..< 299), 0), (Array(5 ..< 300), 0), ([], 0), (Array(0 ..< 100) + [7, 8] + Array(100 ..< 300), 2)] {
            let made = try apply(LoomRustPage.change(3, from: old, to: rows(ids)), to: old)
            XCTAssertEqual(made.value, rows(ids))
            XCTAssertLessThanOrEqual(made.rows, most)
        }
    }

    func testRandomListsAndRecordsArriveWhole() throws {
        var random = SystemRandomNumberGenerator()
        func ids() -> [Int] { (0 ..< Int.random(in: 0 ... 9, using: &random)).map { _ in Int.random(in: 0 ... 3, using: &random) } }
        for _ in 0 ..< 2000 {
            let first = ids(), second = ids()
            XCTAssertEqual(try apply(LoomRustPage.change(0, from: rows(first), to: rows(second)), to: rows(first)).value, rows(second))
            let old = Value.record(["count": .int(first.count), "rows": rows(first), "side": rows(second)])
            for new in [Value.record(["count": .int(first.count), "rows": rows(second), "side": rows(first)]), .record(["count": .int(-1), "rows": rows(second), "side": rows(second)]), .record(["rows": rows(second)]), .null] {
                XCTAssertEqual(try apply(LoomRustPage.change(0, from: old, to: new), to: old).value, new)
            }
        }
    }

    func testAPacketHoldsEveryValueByteForByte() {
        let value = Value.list([.null, .bool(false), .bool(true), .int(-2), .double(1.5), .double(-0.0), .string("é"), .list([]), .record(["b": .int(256), "a": .string("")])])
        XCTAssertEqual(LoomRustPacket(value).bytes, Array("LPI1".utf8) + [6, 9, 0, 0, 0, 0, 1, 2, 3, 254, 255, 255, 255, 255, 255, 255, 255, 4, 0, 0, 0, 0, 0, 0, 248, 63,
                                                                          4, 0, 0, 0, 0, 0, 0, 0, 128, 5, 2, 0, 0, 0, 195, 169, 6, 0, 0, 0, 0,
                                                                          7, 2, 0, 0, 0, 1, 0, 0, 0, 97, 5, 0, 0, 0, 0, 1, 0, 0, 0, 98, 3, 0, 1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(LoomRustPacket(.double(-0.0)).bytes, Array("LPI1".utf8) + [4, 0, 0, 0, 0, 0, 0, 0, 128])
        XCTAssertEqual(LoomRustPacket(.spans(LoomParsedSpans(plain: "hi"))).bytes, LoomRustPacket(.list([.record(["text": .string("hi")])])).bytes)
        XCTAssertEqual(LoomRustPacket(value).bytes, LoomRustPacket.encodeFallback(value))
        for size in [CGSize(width: 0, height: 0), CGSize(width: -0.0, height: 123.5), CGSize(width: 412.25, height: 9999.75)] {
            XCTAssertEqual(LoomRustPacket.size(size), LoomRustPacket(.list([.double(Double(size.width)), .double(Double(size.height))])).bytes)
        }
    }

    func testFastPacketMatchesFallbackOnShapesStringsDoublesAndSpans() {
        let bridged = (NSString(string: "héllo 😀 world!") as String)
        let strings = (0 ... 34).map { String(repeating: "x", count: $0) } + ["", "a", "é", "😀", bridged]
        var cases: [Value] = strings.map { .string($0) }
        for count in [0, 1, 2, 7, 8, 9, 15, 16, 17, 60] {
            let doubles = (0 ..< count).map { Value.double(Double($0) * 0.125 - 1.0) }
            cases.append(.list(doubles))
            cases.append(.list(doubles + [.string("tail"), .null]))
            cases.append(.list([.int(1)] + doubles))
        }
        for keyLen in [0, 1, 3, 4, 5, 11, 12, 13, 25] {
            cases.append(.record([String(repeating: "k", count: keyLen): .null]))
        }
        let shared = LoomShape.of(["a", "b", "longKeyNameHere", "s", "w"])
        let alt = LoomShape.of(["id", "z"])
        let rows: [Value] = (0 ..< 24).map { i in
            if i % 3 == 0 {
                return .record(LoomRecord(shape: alt, values: [.int(i), .spans(LoomParsedSpans(plain: "span \(i)"))]))
            }
            return .record(LoomRecord(shape: shared, values: [
                .string(strings[i % strings.count]),
                .bool(i % 2 == 0),
                .double(Double(i)),
                .spans(LoomParsedSpans(plain: "msg \(i)")),
                .list((0 ..< (i % 18)).map { .double(Double($0)) }),
            ]))
        }
        cases.append(.list(rows))
        let wide = LoomRecord(pairs: (0 ..< 80).map { ("field_\($0)", .int($0)) })
        cases.append(.list([.record(wide), .record(wide)]))
        for sent in cases {
            let fast = LoomRustPacket(sent).bytes
            let fallback = LoomRustPacket.encodeFallback(sent)
            XCTAssertEqual(fast, fallback)
        }
    }

    func testRandomValuesComeBackFromAPacket() {
        var random = SystemRandomNumberGenerator()
        func number() -> UInt64 { random.next() >> UInt64.random(in: 0 ... 63, using: &random) }
        func value(_ depth: Int) -> Value {
            switch Int.random(in: 0 ... (depth < 5 ? 7 : 4), using: &random) {
            case 0: return .null
            case 1: return .bool(Bool.random(using: &random))
            case 2: return .int(Int(truncatingIfNeeded: number()))
            case 3: return .double(Double(number()) / 3)
            case 4: return .string(String(repeating: "aé😀", count: Int(number() % 90)))
            case 5: return .list((0 ..< number() % 40).map { _ in .double(Double(number())) } + [value(depth + 1)])
            case 6: return .list((0 ..< number() % 9).map { _ in value(depth + 1) })
            default: return .record(LoomRecord(pairs: (0 ..< number() % 90).map { ("key \($0)", value(depth + 3)) }))
            }
        }
        for _ in 0 ..< 500 {
            let sent = value(0)
            let bytes = LoomRustPacket(sent).bytes
            XCTAssertEqual(bytes, LoomRustPacket.encodeFallback(sent))
            var reader = LoomRustReader(Array(bytes.dropFirst(4)))
            XCTAssertEqual(reader.value(), sent)
            XCTAssertTrue(reader.isAtEnd)
        }
    }

    func testOnlyBranchesWithAScrollAreaAreSearched() {
        let nodes = [Node(kind: .vstack, children: [1, 4]), Node(kind: .conditional, children: [2]), Node(kind: .group, children: [3]), Node(kind: .hscroll, children: [5]),
                     Node(kind: .hstack, children: [5, 5]), Node(kind: .text), Node(kind: .vstack, children: [99])]
        XCTAssertEqual(LoomRustPage.scrollBranches(nodes), [true, true, true, false, false, false, true])
    }
}
#endif
