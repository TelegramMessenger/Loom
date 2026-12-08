import Foundation
import XCTest
import LoomGeometry
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUICore
@testable import LoomUIWindows

final class TextEngineTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        let engine = LoomTextEngine(theme: .light, host: nil)

        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { engine.measure(element, maxWidth: maxWidth) }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 16, height: 16) }
    }

    private let sentence = "The quick brown fox jumps over the lazy dog"

    private func layout(_ source: String, width: CGFloat, measurer: Measurer) throws -> [String: Element] {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        LayoutEngine(measurer: measurer).layout(runtime.root, in: CGSize(width: width, height: 1000))
        var found: [String: Element] = [:]
        runtime.root.forEachDescendant { if !$0.style.id.isEmpty { found[$0.style.id] = $0 } }
        return found
    }

    func testLayoutMeasuresTextWithTheEngine() throws {
        let measurer = Measurer()
        let e = try layout("""
        VStack(alignment: .leading) {
            Text("Hello").id("short")
            Text("\(sentence)").id("long")
        }
        """, width: 120, measurer: measurer)
        let short = try XCTUnwrap(e["short"])
        let long = try XCTUnwrap(e["long"])
        let shortBox = try XCTUnwrap(short.textLayout as? TextBox)
        let longBox = try XCTUnwrap(long.textLayout as? TextBox)
        let base = LoomTextBase(LoomTheme.light.font(FontSpec()))
        let lineHeight = base.lineHeight + base.spacing
        XCTAssertEqual(shortBox.size.height, lineHeight)
        XCTAssertEqual(short.frame.size, shortBox.size)
        XCTAssertTrue(longBox.wrapped)
        XCTAssertGreaterThan(longBox.lines.count, 1)
        XCTAssertLessThanOrEqual(long.frame.width, 120)
        XCTAssertEqual(long.frame.height, longBox.size.height)
        XCTAssertEqual(longBox.size.height, CGFloat(longBox.lines.count) * lineHeight)
    }

    func testRemeasuringHitsTheCache() throws {
        let measurer = Measurer()
        let source = """
        VStack { Text("\(sentence)").id("long") }
        """
        _ = try layout(source, width: 120, measurer: measurer)
        let layouts = measurer.engine.layouts
        XCTAssertGreaterThan(layouts, 0)
        let again = try layout(source, width: 120, measurer: measurer)
        XCTAssertEqual(measurer.engine.layouts, layouts)
        XCTAssertGreaterThan(measurer.engine.hits, 0)
        XCTAssertNotNil(again["long"]?.textLayout as? TextBox)
    }

    func testHostedSpansFallBackWithoutAHost() throws {
        let measurer = Measurer()
        let e = try layout("""
        VStack { Text(spans: [["text": "Fallback", "host": "chat/m1", "gen": 42]]).id("hosted") }
        """, width: 300, measurer: measurer)
        let box = try XCTUnwrap(e["hosted"]?.textLayout as? TextBox)
        XCTAssertTrue(box.key.hostFallback)
        XCTAssertNil(box.key.host)
        XCTAssertEqual(box.string, "Fallback")
    }

    func testPreparedKeysAreCachedForEachWidth() {
        let engine = LoomTextEngine(theme: .light, host: nil)
        let keys = (0..<20).map { TextKey(text: "\(sentence) \($0)", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false) }
        engine.prepare(keys.map { ($0, [CGFloat(100)]) })
        for k in keys {
            XCTAssertTrue(engine.isCached(k, width: .greatestFiniteMagnitude))
            XCTAssertTrue(engine.isCached(k, width: 100))
            XCTAssertEqual(engine.cachedWidths(k).count, 2)
        }
        XCTAssertEqual(engine.layouts, 40)
    }

    func testParallelMapKeepsTheOrder() {
        XCTAssertEqual(LoomTextEngine.parallelMap(1000) { $0 * 2 }.map { $0 ?? -1 }, (0..<1000).map { $0 * 2 })
        XCTAssertEqual(LoomTextEngine.parallelMap(1) { $0 + 7 }, [7])
    }
}
