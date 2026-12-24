import LoomCompiler
@testable import LoomCore
import XCTest

final class LazyMarginTests: XCTestCase {
    private enum Shape: CaseIterable {
        case list, strip, grid

        var source: String {
            switch self {
            case .list: return "ScrollView { List(spacing: 0) { for i in range(400) key i { Rect().frame(height: 20).fillWidth() } } }.fillWidth().fillHeight()"
            case .strip: return "ScrollView(.horizontal) { List(.horizontal, spacing: 0) { for i in range(400) key i { Rect().frame(width: 20, height: 40) } } }.fillWidth().fillHeight()"
            case .grid: return "ScrollView { LazyGrid(columns: 4, spacing: 0, rowSpacing: 0, cellHeight: 20) { for i in range(1600) key i { Rect().fillWidth() } } }.fillWidth().fillHeight()"
            }
        }

        var columns: Int { self == .grid ? 4 : 1 }
    }

    private struct Stage {
        let shape: Shape
        let session: LoomLayoutSession
        let rows: Element
        let scroll: Element

        init(_ shape: Shape, _ meta: String, _ change: (inout Document) -> Void = { _ in }) throws {
            self.shape = shape
            var document = try LoomCompiler.compile(meta + "\n" + shape.source)
            change(&document)
            session = LoomLayoutSession(document: document, measurer: FixedMeasurer(), visibleRowsOnly: true)
            _ = session.layout(in: CGSize(width: 400, height: 400))
            rows = try XCTUnwrap(session.runtime.lazyForEaches.first)
            var node = rows.layoutParent
            while let current = node, !current.kind.isScroll, current.kind != .hscroll { node = current.layoutParent }
            scroll = try XCTUnwrap(node)
        }

        var lines: [Int] {
            let cells = rows.children.compactMap { $0.locals.last?.asInt }
            return stride(from: 0, to: cells.count, by: shape.columns).map { cells[$0] / shape.columns }
        }

        func scroll(to offset: CGFloat) -> [Int] {
            if shape == .strip { scroll.scrollOffset.x = offset } else { scroll.scrollOffset.y = offset }
            _ = session.layout(in: CGSize(width: 400, height: 400))
            return lines
        }
    }

    private static let journey: [CGFloat] = [0, 137, 1_000, 7_600, 3_311, 3_290, 911, 0]

    func testWithoutTheMetasTheSameRowsAreCreatedAndReleased() throws {
        for shape in Shape.allCases {
            let stage = try Stage(shape, "")
            XCTAssertEqual(stage.lines, Array(0...30), "\(shape)")
            XCTAssertEqual(stage.scroll(to: 1_000), Array(20...30) + Array(40...80), "\(shape)")
            XCTAssertEqual(stage.scroll(to: 1_600), Array(50...110), "\(shape)")
            XCTAssertEqual(stage.scroll(to: 1_000), Array(40...100), "\(shape)")
        }
    }

    func testRowsAreCreatedAsFarAheadAsTheDocumentAsks() throws {
        for shape in Shape.allCases {
            for (margin, last) in [("0.25", 25), ("0.5", 30), ("1", 40), ("3", 80)] {
                XCTAssertEqual(try Stage(shape, "meta lazyMargin = \(margin)").lines, Array(0...last), "\(shape) \(margin)")
            }
        }
        XCTAssertEqual(try Stage(.list, "meta lazyMargin = 1").scroll(to: 4_000), Array(180...240))
    }

    func testTheGridMarginWinsInGridsOnly() throws {
        let both = "meta lazyMargin = 0.25\nmeta lazyGridMargin = 3", grid = "meta lazyGridMargin = 0.25"
        XCTAssertEqual(try Stage(.grid, both).lines, Array(0...80))
        XCTAssertEqual(try Stage(.grid, grid).lines, Array(0...25))
        for shape in [Shape.list, .strip] {
            XCTAssertEqual(try Stage(shape, both).lines, Array(0...25), "\(shape)")
            XCTAssertEqual(try Stage(shape, grid).lines, Array(0...30), "\(shape)")
        }
    }

    func testAMarginOfZeroKeepsAQuarterOfTheViewport() throws {
        for shape in Shape.allCases { XCTAssertEqual(try Stage(shape, "meta lazyMargin = 0").lines, Array(0...25), "\(shape)") }
    }

    func testEveryRowOnTheScreenExistsOnTheWayDownAndBack() throws {
        for shape in Shape.allCases {
            for margin in ["0", "0.25", "3"] {
                let stage = try Stage(shape, "meta lazyMargin = \(margin)")
                for offset in Self.journey {
                    let lines = stage.scroll(to: offset), seen = Int(offset / 20)...min(399, Int(((offset + 400) / 20).rounded(.up)) - 1)
                    XCTAssertTrue(Set(lines).isSuperset(of: seen), "\(shape) \(margin) at \(offset)")
                    XCTAssertEqual(lines, lines.sorted(), "\(shape) \(margin) at \(offset)")
                }
            }
        }
    }

    func testRowsAheadStayWhileNothingMovesAndAfterASmallStep() throws {
        for shape in Shape.allCases {
            for margin in ["0", "0.25", "1", "3"] {
                let stage = try Stage(shape, "meta lazyMargin = \(margin)")
                for offset in Self.journey {
                    let lines = stage.scroll(to: offset), rows = stage.rows.children, generation = stage.session.rowGeneration
                    XCTAssertEqual(stage.scroll(to: offset), lines, "\(shape) \(margin) at \(offset)")
                    XCTAssertTrue(zip(stage.rows.children, rows).allSatisfy { $0 === $1 }, "\(shape) \(margin) at \(offset)")
                    XCTAssertEqual(stage.session.rowGeneration, generation, "\(shape) \(margin) at \(offset)")
                }
                let before = stage.rows.children
                _ = stage.scroll(to: 40)
                _ = stage.scroll(to: 0)
                XCTAssertTrue(Set(stage.rows.children.map(ObjectIdentifier.init)).isSuperset(of: before.map(ObjectIdentifier.init)), "\(shape) \(margin)")
            }
        }
    }

    func testAMarginThatIsNotAPositiveNumberIsIgnored() throws {
        for value in [Value.double(.nan), .double(.infinity), .double(-0.5), .string("wide"), .null] {
            for (shape, meta) in [(Shape.list, "lazyMargin"), (.grid, "lazyMargin"), (.grid, "lazyGridMargin")] {
                XCTAssertEqual(try Stage(shape, "") { $0.meta[meta] = value }.lines, Array(0...30), "\(shape) \(meta) \(value)")
            }
        }
    }
}
