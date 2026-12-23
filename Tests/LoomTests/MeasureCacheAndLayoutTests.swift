import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class MeasureCacheAndLayoutTests: XCTestCase {
    private final class FixedMeasurer: TextMeasurer {
        let height: CGFloat

        init(height: CGFloat = 17) {
            self.height = height
        }

        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: 40, height: height)
        }

        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func makeFont(name: String, size: CGFloat) -> LoomFont {
        #if canImport(AppKit)
        return LoomFont.systemFont(ofSize: size)
        #else
        return LoomFont(name: name, size: size, ascender: 10, descender: -3, capHeight: 8)
        #endif
    }

    func testMeasureCacheEvictsOldestAndUpdatesInPlace() {
        var cache = LoomTextMeasure.MeasureCache<String, Int>(limit: 3)
        cache.insert(1, for: "a")
        cache.insert(2, for: "b")
        cache.insert(3, for: "c")
        cache.insert(10, for: "a")
        XCTAssertEqual(cache["a"], 10)
        cache.insert(4, for: "d")
        XCTAssertNil(cache["a"])
        XCTAssertEqual(cache["b"], 2)
        XCTAssertEqual(cache["c"], 3)
        XCTAssertEqual(cache["d"], 4)
        cache.insert(5, for: "e")
        XCTAssertNil(cache["b"])
        XCTAssertEqual(cache["c"], 3)
        XCTAssertEqual(cache["d"], 4)
        XCTAssertEqual(cache["e"], 5)
    }

    func testSlantedFacesRetainsRecentEntriesPastLimit() {
        let cache = LoomSlantedFaces()
        let limit = LoomSlantedFaces.limit
        var uprights: [LoomFont] = []
        var slants: [LoomFont] = []
        for i in 0...limit {
            let upright = makeFont(name: "Upright-\(i)", size: 10 + CGFloat(i) * 0.25)
            let made = makeFont(name: "Slant-\(i)", size: 10 + CGFloat(i) * 0.25)
            uprights.append(upright)
            slants.append(made)
            _ = cache.slanted(upright) { made }
        }
        var rebuiltRecent = false
        let recent = cache.slanted(uprights[1]) {
            rebuiltRecent = true
            return makeFont(name: "Replacement-1", size: 20)
        }
        XCTAssertFalse(rebuiltRecent)
        XCTAssertTrue(recent === slants[1])

        var rebuiltOldest = false
        _ = cache.slanted(uprights[0]) {
            rebuiltOldest = true
            return makeFont(name: "Replacement-0", size: 21)
        }
        XCTAssertTrue(rebuiltOldest)
    }

    #if !canImport(AppKit)
    func testKeptFacesRetainsRecentEntriesPastLimit() {
        let cache = LoomKeptFaces()
        let limit = LoomKeptFaces.limit
        weak var oldest: LoomFont?
        weak var second: LoomFont?
        do {
            let f0 = makeFont(name: "Kept-0", size: 12)
            oldest = f0
            _ = cache.resolve { f0 }
            let f1 = makeFont(name: "Kept-1", size: 12)
            second = f1
            _ = cache.resolve { f1 }
            for i in 2...limit {
                let fi = makeFont(name: "Kept-\(i)", size: 12)
                _ = cache.resolve { fi }
            }
        }
        XCTAssertNil(oldest)
        XCTAssertNotNil(second)
        weak var replacement: LoomFont?
        do {
            let dup = makeFont(name: "Kept-1", size: 14)
            replacement = dup
            _ = cache.resolve { dup }
        }
        XCTAssertNotNil(second)
        XCTAssertNil(replacement)
    }
    #endif

    func testLazyRefillWithNonZeroBaseMixedAndCollapsedMeasuredRows() throws {
        let doc = try LoomCompiler.compile("""
        state headerHeight = 30
        state active = false
        LazyVStack(spacing: 2) {
            Rect().frame(height: headerHeight)
            for i in range(6) {
                if i == 0 {
                    Rect().frame(height: active ? 20 : 0)
                } else if i == 1 {
                    Rect().frame(height: active ? 0.1 : 0)
                } else if i == 2 {
                    Rect().frame(height: active ? 18 : 0)
                } else if i == 3 {
                    Rect().frame(height: 0)
                } else {
                    Rect().frame(height: 24)
                }
            }
        }
        """)
        let runtime = LoomRuntime(document: doc)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        for i in [0, 1, 2, 3] { runtime.realize(list, row: i) }
        let engine = LayoutEngine(measurer: FixedMeasurer())
        let size = CGSize(width: 240, height: 600)
        engine.layout(runtime.root, in: size)
        XCTAssertEqual(list.lazyState.listBase, 32)
        XCTAssertEqual(list.estimatedRowHeight, 0)

        runtime.set("active", .bool(true))
        _ = runtime.flush()
        engine.layout(runtime.root, in: size)

        let base: CGFloat = 32
        let expected: [CGFloat] = [
            base,
            base + 22,
            base + 22 + 2.1,
            base + 22 + 2.1 + 20,
            base + 22 + 2.1 + 20 + 2,
            base + 22 + 2.1 + 20 + 2 + 22,
        ]
        XCTAssertEqual(list.estimatedRowHeight, 20)
        XCTAssertEqual(list.rowOffsets.count, 6)
        for i in 0..<6 {
            XCTAssertEqual(list.rowOffsets[i], expected[i], accuracy: 0.0001, "row \(i)")
        }
        XCTAssertEqual(list.totalHeight, expected[5] + 20, accuracy: 0.0001)
    }
}
