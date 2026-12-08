import XCTest
import AppKit
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomGame

final class NavGrid3DTests: XCTestCase {
    override func setUp() {
        Loom3D.install()
        Loom3D.headless = true
    }

    override func tearDown() {
        Loom3D.headless = false
    }

    static let farm = """
    import g3d
    state layout = [[0, 0, 12, 1], [6, 6, 1.5]]
    state route = []
    state ok = false
    state spot = []
    on go(x, z) {
        route = g3d.path("farm", [-8, -8], [x, z], 0.3) ?? []
        ok = g3d.reachable("farm", [-8, -8], [x, z], 0.3) ?? false
        spot = g3d.nearestFree("farm", [x, z], 0.3) ?? []
    }
    Scene3D(camera: .perspective(position: [0, 14, 14])) {
        NavGrid("farm", origin: [-10, -10], size: [20, 20], cell: 0.5, blocked: layout, open: [[0, 0, 1.6, 3]])
        Mesh(.plane).size([20, 1, 20])
    }.frame(height: 200)
    """

    func make(_ source: String, trust: LoomTrust = .user) throws -> (LoomView, LoomScenePlugin) {
        let doc = try LoomCompiler.compile(source, trust: trust)
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        v.startSources()
        v.updateNow()
        return (v, try XCTUnwrap(v.plugin(LoomScenePlugin.self)))
    }

    func points(_ v: Value?) -> [SIMD2<Double>] {
        (v?.asList ?? []).compactMap { p in
            guard let l = p.asList, l.count == 2, let x = l[0].asDouble, let z = l[1].asDouble else { return nil }
            return SIMD2(x, z)
        }
    }

    func crossingX(_ route: [SIMD2<Double>]) -> Double? {
        for (a, b) in zip(route, route.dropFirst()) where (a.y < 0) != (b.y < 0) {
            return a.x + (b.x - a.x) * (0 - a.y) / (b.y - a.y)
        }
        return nil
    }

    func testHandlersGetRoutesAroundTheLayoutAndFollowItsChanges() throws {
        let (v, p) = try make(NavGrid3DTests.farm)
        XCTAssertTrue(v.handle("go", [.double(-2), .double(8)]))
        let route = points(v.runtime.value(of: "route"))
        XCTAssertEqual(route.first, SIMD2(-8, -8))
        XCTAssertEqual(route.last, SIMD2(-2, 8))
        let x = try XCTUnwrap(crossingX(route))
        XCTAssertTrue(x < -6.2 || abs(x) < 0.5, "crosses beside the wall or over the opening, at \(x)")
        XCTAssertEqual(v.runtime.value(of: "ok"), .bool(true))
        XCTAssertEqual(points(.list([v.runtime.value(of: "spot") ?? .null])), [SIMD2(-2, 8)])
        let grid = try XCTUnwrap(p.game.navGrids["farm"]?.grid)
        XCTAssertEqual(grid.columns, 40)
        XCTAssertEqual(grid.blocked.count, 2)
        XCTAssertEqual(grid.open.count, 1)

        v.runtime.set("layout", .list([.list([0, 0, 20, 1].map(Value.double)), .list([6, 6, 1.5].map(Value.double))]))
        v.updateNow()
        XCTAssertTrue(v.handle("go", [.double(-2), .double(8)]))
        let bridged = points(v.runtime.value(of: "route"))
        XCTAssertEqual(abs(try XCTUnwrap(crossingX(bridged))), 0, accuracy: 0.5, "only the opening is left")
        XCTAssertTrue(p.game.navGrids["farm"]?.grid === grid, "the same grid updates in place")
        v.runtime.set("layout", .list([.list([0, 0, 20, 1].map(Value.double)), .list([5.5, 6, 1.5].map(Value.double))]))
        v.updateNow()
        XCTAssertTrue(v.handle("go", [.double(-2), .double(8)]))
        XCTAssertGreaterThan(grid.lastUpdatedCells, 0)
        XCTAssertLessThan(grid.lastUpdatedCells, grid.cellCount / 2, "moving one item rebuilds only the cells around it")
        v.runtime.set("layout", .list([.list([0, 0, 20, 1].map(Value.double)), .list([6, 6, 1.5].map(Value.double))]))
        v.updateNow()

        XCTAssertTrue(v.handle("go", [.double(6), .double(6)]))
        XCTAssertEqual(v.runtime.value(of: "ok"), .bool(false))
        let spot = points(.list([v.runtime.value(of: "spot") ?? .null]))
        XCTAssertEqual(spot.count, 1)
        XCTAssertGreaterThan(simd_distance(spot[0], SIMD2(6, 6)), 1.75)
        let end = try XCTUnwrap(points(v.runtime.value(of: "route")).last)
        XCTAssertGreaterThan(simd_distance(end, SIMD2(6, 6)), 1.75)
        XCTAssertLessThan(simd_distance(end, SIMD2(6, 6)), 2.6)
    }

    func testQueriesTakeRecordShapesAndThreeComponentPoints() throws {
        let source = NavGrid3DTests.farm.replacingOccurrences(of: "state layout = [[0, 0, 12, 1], [6, 6, 1.5]]", with: "state layout = [[\"x\": 0, \"z\": 0, \"w\": 1, \"d\": 12, \"rot\": 90], [\"x\": 6, \"z\": 6, \"r\": 1.5]]")
        let (_, p) = try make(source)
        let route = points(p.query("g3d.path", [.string("farm"), .list([-8, 0, -8].map(Value.double)), .list([-2, 8].map(Value.double)), .double(0.3)]))
        XCTAssertEqual(route.first, SIMD2(-8, -8))
        XCTAssertEqual(route.last, SIMD2(-2, 8))
        XCTAssertEqual(p.game.navGrids["farm"]?.grid.blocked.first?.degrees, 90)
        XCTAssertEqual(p.query("g3d.path", [.string("nope"), .list([0, 0].map(Value.double)), .list([1, 1].map(Value.double))]), .null)
        XCTAssertEqual(p.query("g3d.path", [.string("farm"), .list([0].map(Value.double)), .list([1, 1].map(Value.double))]), .null)
        XCTAssertEqual(p.query("g3d.reachable", [.string("farm"), .list([-8, -8].map(Value.double)), .list([8, -8].map(Value.double))]), .bool(true))
    }

    func testUntrustedScenesAreCappedAndRateLimited() throws {
        let big = NavGrid3DTests.farm.replacingOccurrences(of: "size: [20, 20], cell: 0.5", with: "size: [400, 400], cell: 0.5")
        let (_, huge) = try make(big, trust: .untrusted)
        XCTAssertEqual(huge.query("g3d.path", [.string("farm"), .list([-8, -8].map(Value.double)), .list([8, 8].map(Value.double))]), .null)
        let (_, p) = try make(NavGrid3DTests.farm, trust: .untrusted)
        var answered = 0
        for i in 0..<400 {
            let target = Value.list([.double(Double(i % 16) - 8), .double(8)])
            if p.query("g3d.path", [.string("farm"), .list([-8, -8].map(Value.double)), target, .double(0.3)]) != .null { answered += 1 }
        }
        XCTAssertGreaterThan(answered, 20)
        XCTAssertLessThan(answered, 400)
        let limits = NavLimits3D.forTrust(.untrusted)
        var budget = NavBudget3D()
        XCTAssertEqual((0..<200).filter { _ in budget.admit(limits, now: 10) }.count, 120)
        XCTAssertEqual((0..<200).filter { _ in budget.admit(limits, now: 10.5) }.count, 60)
        budget.work = -limits.workPerSecond / 2
        XCTAssertFalse(budget.admit(limits, now: 10.6))
        XCTAssertTrue(budget.admit(limits, now: 11.2))
    }

    func testCompilerChecksNavGridArguments() throws {
        XCTAssertNoThrow(try LoomCompiler.compile(NavGrid3DTests.farm, trust: .untrusted))
        XCTAssertNoThrow(try LoomCompiler.compile("Scene3D(camera: .ortho) { NavGrid(size: [10, 10]).id(\"a\") }", trust: .untrusted))
        for (source, message) in [
            ("NavGrid(\"a\", cell: 0.5)", "needs size"),
            ("NavGrid(\"a\", size: [10, 10], cell: 0)", "cell:"),
            ("NavGrid(\"a\", size: [10, -1])", "size:"),
            ("NavGrid(\"a\", size: [10, 10], blocked: [[1, 2]])", "blocked:"),
            ("NavGrid(\"a\", size: [10, 10], open: [[\"x\": 1, \"y\": 2]])", "open:"),
            ("NavGrid(\"a\", size: [10, 10], speed: 2)", "NavGrid takes"),
            ("NavGrid(\"a\", size: [10, 10]).position([1, 0, 0])", ".id"),
            ("NavGrid(\"a\", size: [10, 10]) { Mesh(.box) }", "children"),
        ] {
            XCTAssertThrowsError(try LoomCompiler.compile("Scene3D(camera: .ortho) { \(source) }"), source) { error in
                XCTAssertTrue("\(error)".contains(message), "\(source): \(error)")
            }
        }
    }
}
