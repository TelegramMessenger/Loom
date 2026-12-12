import XCTest
@testable import LoomCore
@testable import LoomCompiler

final class LazyGridLayoutTests: XCTestCase {
    private func runtime(_ source: String, items: [Value]) throws -> (LoomRuntime, LayoutEngine) {
        let rt = LoomRuntime(document: try LoomCompiler.compile(source))
        rt.set("items", .list(items))
        _ = rt.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        realiseAll(rt, engine)
        return (rt, engine)
    }

    private func realiseAll(_ rt: LoomRuntime, _ engine: LayoutEngine) {
        if let fe = rt.lazyForEaches.first { for i in 0..<fe.rowCount { rt.realize(fe, row: i) } }
        _ = rt.flush()
        engine.layout(rt.root, in: CGSize(width: 320, height: 480))
    }

    private func forEach(_ rt: LoomRuntime) throws -> Element { try XCTUnwrap(rt.lazyForEaches.first) }

    private let source = """
    state items = []
    ScrollView {
        LazyGrid(columns: 4, spacing: 8, rowSpacing: 12) {
            for item in items key item.id {
                if item.head {
                    Rect().frame(height: 24).section()
                } else {
                    Rect().frame(height: item.h)
                }
            }
        }
    }
    """

    private func cell(_ id: Int, h: Double = 50, head: Bool = false) -> Value {
        .record(["id": .int(id), "h": .double(h), "head": .bool(head)])
    }

    func testSingleHeaderKindEvaluatesTheConditionOncePerItem() throws {
        for modifier in ["sticky", "section"] {
            let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "Header scan", functions: [
                LoomFunction("header", ["index"], kind: .pure, access: .public, summary: "Section start")
            ])])
            var reads = 0
            libraries.implement("probe.header") { args in
                reads += 1
                return .bool((args[0].asInt ?? -1) % 4 == 0)
            }
            let document = try LoomCompiler.compile("""
            import probe
            state items = range(12)
            ScrollView {
                LazyGrid(columns: 3) {
                    for item in items key item {
                        if probe.header(item) { Rect().\(modifier)() }
                        else { Rect() }
                    }
                }
            }
            """, libraries: libraries)
            let rt = LoomRuntime(document: document, libraries: libraries)
            let rows = try forEach(rt)
            XCTAssertEqual(rows.sectionRows, [0, 4, 8])
            XCTAssertEqual(rows.stickyRows, modifier == "sticky" ? [0, 4, 8] : nil)
            XCTAssertEqual(reads, 12)
            let engine = LayoutEngine(measurer: FixedMeasurer())
            engine.layout(rt.root, in: CGSize(width: 320, height: 480))
            reads = 0
            XCTAssertTrue(rt.applyListOps("items", [.insert(at: 5, record: 16)]))
            _ = rt.flush()
            XCTAssertEqual(rows.sectionRows, [0, 4, 5, 9])
            XCTAssertEqual(reads, 1)
        }
    }

    func testMixedSectionAndStickyRowsKeepBothHeaderKinds() throws {
        let (rt, engine) = try runtime("""
        state items = []
        ScrollView {
            LazyGrid(columns: 2) {
                for item in items key item.id {
                    Rect().frame(height: 24).sticky(item.head).section(item.id == 1)
                }
            }
        }
        """, items: [cell(0, head: true), cell(1), cell(2)])
        let rows = try forEach(rt)
        XCTAssertEqual(rows.stickyRows, [0])
        XCTAssertEqual(rows.sectionRows, [0, 1])
        XCTAssertTrue(rt.applyListOps("items", [.patch(key: 2, fields: ["head": true])]))
        realiseAll(rt, engine)
        XCTAssertEqual(rows.stickyRows, [0, 2])
        XCTAssertEqual(rows.sectionRows, [0, 1, 2])
    }

    func testSectionBehindRowBindingsSpansGridAndTracksEdits() throws {
        let source = """
        state items = []
        state enabled = true
        ScrollView {
            LazyGrid(columns: 4, spacing: 8, rowSpacing: 12) {
                for item in items key item.id {
                    let isHeader = enabled && item.head
                    let height = isHeader ? 24 : item.h
                    Rect().frame(height: height).section(isHeader)
                }
            }
        }
        """
        let items = [cell(0), cell(1, head: true), cell(2), cell(3)]
        let (rt, engine) = try runtime(source, items: items)
        let rows = try forEach(rt)
        XCTAssertEqual(rows.sectionRows, [1])
        XCTAssertEqual(rows.gridCellRect(1), CGRect(x: 0, y: 62, width: 320, height: 24))
        XCTAssertEqual(rows.rowOffsets, [0, 62, 98, 98])
        rt.set("enabled", false)
        realiseAll(rt, engine)
        XCTAssertEqual(rows.sectionRows, [])
        XCTAssertEqual(rows.rowOffsets, [0, 0, 0, 0])
        rt.set("enabled", true)
        realiseAll(rt, engine)
        XCTAssertEqual(rows.sectionRows, [1])
        rt.applyListOps("items", [.patch(key: 2, fields: ["head": true])])
        realiseAll(rt, engine)
        XCTAssertEqual(rows.sectionRows, [1, 2])
        XCTAssertEqual(rows.rowOffsets, [0, 62, 98, 134])
    }

    func testStickyBindingFollowsIndexThroughConditionalAndInsert() throws {
        let source = """
        state items = []
        state show = true
        ScrollView {
            List {
                for item, i in items key item.id {
                    let even = i % 2 == 0
                    let visible = even && show
                    if visible {
                        let mode = item.head ? "fixed" : true
                        Rect().frame(height: 24).sticky(mode)
                    } else {
                        Rect().frame(height: 40)
                    }
                }
            }
        }
        """
        let (rt, engine) = try runtime(source, items: [cell(0, head: true), cell(1), cell(2), cell(3)])
        let rows = try forEach(rt)
        XCTAssertEqual(rows.stickyRows, [0, 2])
        XCTAssertTrue(rows.stickyFixed)
        XCTAssertEqual(rows.stickyHeader(top: 70)?.row, 2)
        XCTAssertTrue(rt.applyListOps("items", [.insert(at: 0, record: cell(4))]))
        realiseAll(rt, engine)
        XCTAssertEqual(rows.stickyRows, [0, 2, 4])
        XCTAssertFalse(rows.stickyFixed)
        rt.set("show", false)
        realiseAll(rt, engine)
        XCTAssertEqual(rows.stickyRows, [])
    }

    func testHeaderScanSkipsUnrelatedBindingsUntilRowIsRealized() throws {
        let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "Row content", functions: [
            LoomFunction("title", ["index"], kind: .pure, access: .public, summary: "Row title")
        ])])
        var reads = 0
        libraries.implement("probe.title") { args in
            reads += 1
            return .string(args[0].text)
        }
        let document = try LoomCompiler.compile("""
        import probe
        state items = range(1000)
        ScrollView {
            List {
                for item in items key item {
                    let title = probe.title(item)
                    let group = item % 100
                    let header = group == 0
                    Text(title).sticky(header)
                }
            }
        }
        """, libraries: libraries)
        let rt = LoomRuntime(document: document, libraries: libraries)
        let rows = try forEach(rt)
        XCTAssertEqual(rows.stickyRows, Array(stride(from: 0, to: 1000, by: 100)))
        XCTAssertEqual(reads, 0)
        rt.realize(rows, row: 5)
        XCTAssertEqual(reads, 1)
    }

    func testGeometryForFixedAndAdaptiveColumns() throws {
        let (rt, _) = try runtime(source, items: (0..<5).map { cell($0) })
        let g = try XCTUnwrap(try forEach(rt).gridGeometry)
        XCTAssertEqual(g.columns, 4)
        XCTAssertEqual(g.cellWidth, 74)
        XCTAssertEqual(g.x(column: 3), 246)
        let (rt2, _) = try runtime(source.replacingOccurrences(of: "columns: 4", with: "minCellWidth: 100"), items: (0..<5).map { cell($0) })
        XCTAssertEqual(try forEach(rt2).gridGeometry?.columns, 3)
        let (rt3, _) = try runtime(source.replacingOccurrences(of: "columns: 4", with: "minCellWidth: 400"), items: (0..<5).map { cell($0) })
        XCTAssertEqual(try forEach(rt3).gridGeometry?.columns, 1)
    }

    func testOffsetsShareARowAndTakeTheTallestCell() throws {
        let (rt, _) = try runtime(source, items: [cell(0), cell(1, h: 70), cell(2), cell(3), cell(4), cell(5)])
        let fe = try forEach(rt)
        XCTAssertEqual(fe.rowOffsets, [0, 0, 0, 0, 82, 82])
        XCTAssertEqual(fe.totalHeight, 132)
        XCTAssertEqual(fe.gridColumn(5), 1)
        XCTAssertEqual(fe.gridRowStart(5), 4)
        XCTAssertEqual(fe.gridCellRect(5), CGRect(x: 82, y: 82, width: 74, height: 50))
    }

    func testSectionsRestartColumns() throws {
        let items = [cell(0, head: true), cell(1), cell(2), cell(3, head: true), cell(4), cell(5), cell(6), cell(7), cell(8)]
        let (rt, _) = try runtime(source, items: items)
        let fe = try forEach(rt)
        XCTAssertEqual(fe.sectionRows, [0, 3])
        XCTAssertEqual(fe.rowOffsets, [0, 36, 36, 98, 134, 134, 134, 134, 196])
        XCTAssertEqual(fe.gridColumn(8), 0)
        XCTAssertNil(fe.gridColumn(3))
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 200, y: 140)), 6)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 200, y: 100)), 3)
    }

    func testIncrementalEditReflowsFollowingCellsIntoNewColumns() throws {
        let src = source
        let (rt, engine) = try runtime(src, items: (0..<10).map { cell($0) })
        let fe = try forEach(rt)
        XCTAssertEqual(fe.rowOffsets[8], 124)
        rt.set("items", .list((1..<10).map { cell($0) }))
        _ = rt.flush()
        realiseAll(rt, engine)
        XCTAssertEqual(fe.rowOffsets, [0, 0, 0, 0, 62, 62, 62, 62, 124])
        XCTAssertEqual(fe.totalHeight, 174)
        rt.set("items", .list([cell(100)] + (1..<10).map { cell($0) }))
        _ = rt.flush()
        realiseAll(rt, engine)
        XCTAssertEqual(fe.rowOffsets, [0, 0, 0, 0, 62, 62, 62, 62, 124, 124])
    }

    func testUniformCellHeightIsArithmetic() throws {
        let (rt, _) = try runtime("""
        state items = []
        ScrollView {
            LazyGrid(columns: 3, spacing: 4, cellHeight: 40) {
                for item in items key item.id { Rect().frame(height: 999) }
            }
        }
        """, items: (0..<3000).map { cell($0) })
        let fe = try forEach(rt)
        XCTAssertEqual(fe.rowOffsets[2999], 999 * 44)
        XCTAssertEqual(fe.totalHeight, 1000 * 44 - 4)
    }

    func testGridLookupBoundariesAndAxisUnchangedResize() throws {
        let items = [
            cell(0), cell(1),
            cell(2, head: true),
            cell(3), cell(4), cell(5), cell(6), cell(7),
            cell(8, head: true),
            cell(9)
        ]
        let (rt, engine) = try runtime(source, items: items)
        let fe = try forEach(rt)
        XCTAssertEqual(fe.sectionRows, [2, 8])
        XCTAssertEqual(fe.gridSectionStart(0).start, 0)
        XCTAssertFalse(fe.gridSectionStart(0).header)
        XCTAssertEqual(fe.gridSectionStart(1).start, 0)
        XCTAssertFalse(fe.gridSectionStart(1).header)
        XCTAssertEqual(fe.gridSectionStart(2).start, 2)
        XCTAssertTrue(fe.gridSectionStart(2).header)
        XCTAssertEqual(fe.gridSectionStart(3).start, 3)
        XCTAssertFalse(fe.gridSectionStart(3).header)
        XCTAssertEqual(fe.gridSectionStart(7).start, 3)
        XCTAssertFalse(fe.gridSectionStart(7).header)
        XCTAssertEqual(fe.gridSectionStart(8).start, 8)
        XCTAssertTrue(fe.gridSectionStart(8).header)
        XCTAssertEqual(fe.gridSectionStart(9).start, 9)
        XCTAssertFalse(fe.gridSectionStart(9).header)

        XCTAssertEqual(fe.lazyIndex(atMain: -10), 0)
        XCTAssertEqual(fe.lazyIndex(atMain: 0), 1)
        XCTAssertEqual(fe.lazyIndex(atMain: 62), 2)
        XCTAssertEqual(fe.lazyIndex(atMain: 98), 6)
        XCTAssertEqual(fe.lazyIndex(atMain: 10_000), 9)
        XCTAssertEqual(fe.lazyIndex(atMain: .nan), 0)

        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: -50, y: -10)), 0)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 400, y: 0)), 1)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 0, y: 62)), 2)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 0, y: 98)), 3)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 246, y: 98)), 6)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 300, y: 160)), 7)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 300, y: 10_000)), 9)
        XCTAssertEqual(fe.gridIndex(at: CGPoint(x: 0, y: CGFloat.nan)), 0)

        XCTAssertNil(fe.gridCellRect(-1))
        XCTAssertNil(fe.gridCellRect(10))
        XCTAssertEqual(fe.gridCellRect(2), CGRect(x: 0, y: 62, width: 320, height: 24))
        XCTAssertEqual(fe.gridCellRect(7), CGRect(x: 0, y: 160, width: 74, height: 50))

        engine.fillGrid(fe, from: 6, try XCTUnwrap(fe.gridGeometry))
        XCTAssertEqual(fe.rowOffsets, [0, 0, 62, 98, 98, 98, 98, 160, 222, 258])
        XCTAssertEqual(fe.totalHeight, 308)

        let uniformSource = """
        state items = []
        ScrollView {
            LazyGrid(columns: 4, spacing: 8, rowSpacing: 12, cellHeight: 40) {
                for item in items key item.id { Rect().frame(height: 40) }
            }
        }
        """
        let (rtUniform, engineUniform) = try runtime(uniformSource, items: (0..<12).map { cell($0) })
        let feUniform = try forEach(rtUniform)
        let walksBefore = engineUniform.listWalks
        engineUniform.layout(rtUniform.root, in: CGSize(width: 400, height: 480))
        XCTAssertEqual(engineUniform.listWalks, walksBefore)
        XCTAssertEqual(feUniform.gridGeometry?.columns, 4)
        XCTAssertEqual(feUniform.gridGeometry?.width, 400)
        XCTAssertEqual(feUniform.rowOffsets, [0, 0, 0, 0, 52, 52, 52, 52, 104, 104, 104, 104])
    }
}
