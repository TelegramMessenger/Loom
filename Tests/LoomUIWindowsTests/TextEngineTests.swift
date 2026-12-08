import Foundation
import XCTest
import LoomGeometry
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUICore
@testable import LoomUIWindows

final class TextEngineTests: XCTestCase {
    private final class Sizing: LoomImageSizing {
        var asked = 0

        func handles(_ name: String) -> Bool { name.hasPrefix("remote") }

        func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
            asked += 1
            return CGSize(width: 20 * scale, height: 15 * scale)
        }
    }

    private func image(width: Int, height: Int) -> LoomCGImage {
        LoomCoreImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: LoomColorSpace(name: LoomColorSpace.sRGB)!, bitmapInfo: LoomBitmapInfo(rawValue: LoomImageAlphaInfo.premultipliedLast.rawValue), provider: LoomDataProvider(data: Data(count: width * height * 4))!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    private let sentence = "The quick brown fox jumps over the lazy dog"

    private func layout(_ source: String, width: CGFloat, measurer: LoomTextEngine) throws -> [String: Element] {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        LayoutEngine(measurer: measurer).layout(runtime.root, in: CGSize(width: width, height: 1000))
        var found: [String: Element] = [:]
        runtime.root.forEachDescendant { if !$0.style.id.isEmpty { found[$0.style.id] = $0 } }
        return found
    }

    func testLayoutMeasuresTextWithTheEngine() throws {
        let measurer = LoomTextEngine(theme: .light, host: nil)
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
        let measurer = LoomTextEngine(theme: .light, host: nil)
        let source = """
        VStack { Text("\(sentence)").id("long") }
        """
        _ = try layout(source, width: 120, measurer: measurer)
        let layouts = measurer.layouts
        XCTAssertGreaterThan(layouts, 0)
        let again = try layout(source, width: 120, measurer: measurer)
        XCTAssertEqual(measurer.layouts, layouts)
        XCTAssertGreaterThan(measurer.hits, 0)
        XCTAssertNotNil(again["long"]?.textLayout as? TextBox)
    }

    func testHostedSpansFallBackWithoutAHost() throws {
        let measurer = LoomTextEngine(theme: .light, host: nil)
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

    func testImagesTakeTheirSizeFromTheThemeOrTheSource() throws {
        var theme = LoomTheme.light
        let star = image(width: 32, height: 24)
        theme.images = { $0 == "star" ? star : nil }
        let engine = LoomTextEngine(theme: theme, host: nil)
        let sizing = Sizing()
        engine.images = sizing
        let source = """
        VStack(alignment: .leading) {
            Image("star").id("star")
            Image("remote.a").id("remote")
            Image("missing").id("missing")
            Image("missing").frame(width: 10).id("wide")
        }
        """
        var e = try layout(source, width: 300, measurer: engine)
        XCTAssertEqual(e["star"]?.frame.size, CGSize(width: 16, height: 12))
        XCTAssertEqual(e["remote"]?.frame.size, CGSize(width: 40, height: 30))
        XCTAssertEqual(e["missing"]?.frame.size, CGSize(width: 17, height: 17))
        XCTAssertEqual(e["wide"]?.frame.size, CGSize(width: 10, height: 10))
        let asked = sizing.asked
        XCTAssertGreaterThan(asked, 0)
        e = try layout(source, width: 300, measurer: engine)
        XCTAssertEqual(sizing.asked, asked)
        engine.scale = 3
        e = try layout(source, width: 300, measurer: engine)
        XCTAssertEqual(e["remote"]?.frame.size, CGSize(width: 60, height: 45))
        XCTAssertGreaterThan(sizing.asked, asked)
    }

    func testFirstBaselineIsTheFirstLinesOrigin() throws {
        let engine = LoomTextEngine(theme: .light, host: nil)
        let e = try layout("""
        VStack { Text("Hello").id("t") }
        """, width: 300, measurer: engine)
        let t = try XCTUnwrap(e["t"])
        let box = try XCTUnwrap(t.textLayout as? TextBox)
        XCTAssertEqual(engine.firstBaseline(t), box.origins.first?.y)
        XCTAssertGreaterThan(engine.firstBaseline(t) ?? 0, 0)
    }
}
