import Foundation
import XCTest
import LoomGeometry
@testable import LoomCore
@testable import LoomUICore
@testable import LoomUIWindows

final class TextBoxCacheTests: XCTestCase {
    private func key(_ text: String) -> TextKey {
        TextKey(text: text, font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
    }

    private func box(_ text: String, width: CGFloat = .greatestFiniteMagnitude, natural: CGFloat = 50) -> TextBox {
        TextBox(key: key(text), width: width, lines: [], origins: [], size: CGSize(width: min(natural, width), height: 10))
    }

    func testLeastRecentlyUsedKeyIsEvicted() {
        var cache = LoomTextBoxCache(limit: 2)
        cache.insert(box("a"), finiteLimit: 2)
        cache.insert(box("b"), finiteLimit: 2)
        XCTAssertNotNil(cache.box(key("a"), width: 80) { _ in true })
        cache.insert(box("c"), finiteLimit: 2)
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.evictions, 1)
        XCTAssertNil(cache.box(key("b"), width: 80) { _ in true })
        XCTAssertNotNil(cache.box(key("a"), width: 80) { _ in true })
        XCTAssertNotNil(cache.box(key("c"), width: 80) { _ in true })
        XCTAssertNil(cache.box(key("a"), width: 20) { _ in true })
    }

    func testFiniteWidthsPerKeyAreLimited() {
        var cache = LoomTextBoxCache()
        cache.insert(box("a"), finiteLimit: 2)
        cache.insert(box("a"), finiteLimit: 2)
        for width: CGFloat in [10, 20, 20, 30] { cache.insert(box("a", width: width), finiteLimit: 2) }
        XCTAssertEqual(cache.widths(key("a")), [.greatestFiniteMagnitude, 20, 30])
        XCTAssertEqual(cache.count, 3)
        cache.insert(box("a", width: 40), finiteLimit: 1)
        XCTAssertEqual(cache.widths(key("a")), [.greatestFiniteMagnitude, 40])
        XCTAssertEqual(cache.count, 2)
    }

    func testRefusedBoxIsDropped() {
        var cache = LoomTextBoxCache()
        cache.insert(box("a"), finiteLimit: 2)
        XCTAssertNil(cache.box(key("a"), width: 80) { _ in false })
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.widths(key("a")), [])
    }

    func testDroppingSizedBoxesKeepsIdealOnesAndReusesSlots() {
        var cache = LoomTextBoxCache()
        cache.insert(box("a"), finiteLimit: 2)
        cache.insert(box("a", width: 30), finiteLimit: 2)
        cache.insert(box("b", width: 30), finiteLimit: 2)
        cache.dropSizedBoxes()
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.widths(key("a")), [.greatestFiniteMagnitude])
        XCTAssertNil(cache.box(key("b"), width: 30) { _ in true })
        cache.insert(box("c"), finiteLimit: 2)
        cache.insert(box("d"), finiteLimit: 2)
        XCTAssertEqual(cache.count, 3)
        XCTAssertNotNil(cache.box(key("c"), width: 80) { _ in true })
    }

    func testRemovingAllKeepsTheEvictionCount() {
        var cache = LoomTextBoxCache(limit: 1)
        cache.insert(box("a"), finiteLimit: 2)
        cache.insert(box("b"), finiteLimit: 2)
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.evictions, 1)
        XCTAssertNil(cache.box(key("b"), width: 80) { _ in true })
        cache.insert(box("c"), finiteLimit: 2)
        XCTAssertEqual(cache.count, 1)
    }

    func testSharedPoolHoldsBoxesWeaklyInARing() {
        let pool = LoomSharedTextBoxes(limit: 2)
        let keys = (0..<3).map { LoomSharedTextBoxes.Key(palette: 1, text: key("\($0)"), width: 10) }
        let kept = (0..<3).map { box("\($0)") }
        for (k, b) in zip(keys, kept) { pool.set(k, b) }
        XCTAssertEqual(pool.count, 2)
        XCTAssertNil(pool.get(keys[0]))
        XCTAssertTrue(pool.get(keys[2]) === kept[2])
        let gone = LoomSharedTextBoxes.Key(palette: 2, text: key("gone"), width: 10)
        pool.set(gone, box("gone"))
        XCTAssertNil(pool.get(gone))
        XCTAssertEqual(LoomSharedTextBoxes.palette(.light), LoomSharedTextBoxes.palette(.light))
        XCTAssertNotEqual(LoomSharedTextBoxes.palette(.dark), LoomSharedTextBoxes.palette(.light))
    }
}
