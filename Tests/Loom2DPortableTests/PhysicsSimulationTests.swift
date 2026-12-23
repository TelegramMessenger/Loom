import Foundation
import LoomCompiler
import LoomCore
import LoomCoreAnimation
import LoomGeometry
import LoomSIMD
import LoomUI
import XCTest
@testable import Loom2D

final class PhysicsSimulationTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 10 * CGFloat(element.style.text.count), height: 16) }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Host: LoomRuntimeDelegate, LoomPhysicsHost {
        let session: LoomLayoutSession
        let trust: LoomTrust
        var effectBudget: LoomEffectBudget?
        var events: [String] = []
        var now = 0.0
        let frames = LoomFrameClockRegistry()
        private(set) lazy var physicsSimulation: LoomPhysicsSimulation? = LoomPhysicsSimulation(host: self, document: runtime.document, pointerTime: { [unowned self] in now })
        var runtime: LoomRuntime { session.runtime }
        var physics: LoomPhysicsSimulation { physicsSimulation! }

        init(_ source: String, trust: LoomTrust = .app, budget: LoomEffectBudget? = nil) throws {
            Loom2D.registerFunctions()
            self.trust = trust
            effectBudget = budget
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: Measurer(), libraries: .standard, trust: trust)
            runtime.delegate = self
            physics.uptimeNanoseconds = { 0 }
            runtime.activateSources()
            update()
        }

        func update() {
            _ = session.layout(in: CGSize(width: 400, height: 600))
            physics.sync()
        }

        func run(_ seconds: Double, fps: Double = 60) {
            for _ in 0..<Int((seconds * fps).rounded()) {
                now += 1 / fps
                physics.tick(1 / fps)
                update()
            }
        }

        func set(_ name: String, _ value: Value) {
            runtime.set(name, value)
            update()
        }

        func element(withId id: String) -> Element? {
            var found: Element?
            runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
            return found
        }

        func place(_ id: String) throws -> CGPoint {
            guard case let .record(r) = physics.query("p2d.body", [.string(id)]) else { throw XCTSkip("no body \(id)") }
            return CGPoint(x: r["x"]?.asDouble ?? .nan, y: r["y"]?.asDouble ?? .nan)
        }

        func handlePhysics(_ name: String, _ arguments: [Value]) {
            events.append(([name] + arguments.map { $0.asString ?? "\($0.asDouble ?? .nan)" }).joined(separator: " "))
            _ = runtime.handle(name, arguments)
        }

        func physicsPoint(_ point: CGPoint, in container: Element) -> CGPoint? { CGPoint(x: point.x - container.frame.minX, y: point.y - container.frame.minY) }
        func interactiveElement(at point: CGPoint) -> Element? { nil }
        func updateNow() { update() }
        func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
            let id = frames.add(maxFps: maxFps, tick: tick)
            return { [frames] in frames.remove(id) }
        }
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {}
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}
    }

    private func record(_ pairs: (String, Value)...) -> Value { .record(LoomRecord(pairs: pairs)) }

    private func element(_ source: String) throws -> Element {
        try XCTUnwrap(Host("Physics { \(source).id(\"it\") }.frame(width: 400, height: 600)").element(withId: "it"))
    }

    func testContainerArgumentsStayInTheirRanges() {
        let wild = P2Configuration(record(("scale", .double(0)), ("gravity", .list([.double(.nan), .double(1e30)])), ("substeps", .double(1e30)), ("hz", .double(-4)),
                                          ("seed", .double(-1e300)), ("maxBodies", .double(1e18)), ("inertia", .double(7)), ("bounds", .bool(false)), ("paused", .bool(true))), trust: .app, budget: nil)
        XCTAssertEqual(wild.scale, 50)
        XCTAssertEqual(wild.gravity, V2(0, 1e6))
        XCTAssertEqual(wild.substeps, 8)
        XCTAssertEqual(wild.hz, 30)
        XCTAssertEqual(wild.seed, 9_007_199_254_740_991)
        XCTAssertEqual(wild.maxBodies, 4000)
        XCTAssertEqual(wild.inertia, 1)
        XCTAssertFalse(wild.bounds)
        XCTAssertTrue(wild.paused)
        let bad = P2Configuration(record(("scale", .double(.nan)), ("substeps", .double(.infinity)), ("hz", .double(.nan)), ("seed", .double(.nan)), ("maxBodies", .double(.nan)), ("gravity", .string("down"))), trust: .app, budget: nil)
        XCTAssertEqual(bad, P2Configuration())
    }

    func testTrustAndBudgetLimitTheContainer() {
        let wanted = record(("maxBodies", .int(4000)), ("hz", .int(240)), ("substeps", .int(8)), ("continuous", .bool(true)))
        XCTAssertEqual(P2Configuration(wanted, trust: .untrusted, budget: nil).maxBodies, 200)
        XCTAssertEqual(P2Configuration(wanted, trust: .user, budget: nil).maxBodies, 1000)
        XCTAssertFalse(P2Configuration(wanted, trust: .app, budget: nil).continuous)
        let run = P2Configuration(wanted, trust: .untrusted, budget: .plugin)
        XCTAssertEqual([Double(run.maxBodies), run.displayHz, Double(run.hz), Double(run.substeps)], [200, 60, 120, 4])
        let game = P2Configuration(wanted, trust: .user, budget: .pluginGame)
        XCTAssertTrue(game.continuous)
        XCTAssertEqual([Double(game.maxBodies), game.displayHz, Double(game.hz)], [320, 60, 60])
    }

    func testBodyArgumentsStayInTheirRanges() throws {
        let e = try element("Rect().frame(width: 40, height: 20)")
        func plan(_ pairs: (String, Value)...) -> P2BodyPlan { P2BodyPlan(e, LoomRecord(pairs: pairs), at: CGPoint(x: 100, y: 50), scale: 50, bits: { _ in nil }) }
        let wild = plan(("density", .double(1e30)), ("friction", .double(-1)), ("restitution", .double(9)), ("velocity", .list([.double(1e30), .double(.nan)])), ("spin", .double(1e9)), ("linearDamping", .double(.nan)))
        XCTAssertEqual(wild.type, .dynamic)
        XCTAssertEqual(wild.shape.density, 1000)
        XCTAssertEqual(wild.shape.friction, 0)
        XCTAssertEqual(wild.shape.restitution, 1.5)
        XCTAssertEqual(wild.body.linearVelocity, V2(400, 0))
        XCTAssertEqual(wild.body.angularVelocity, 7200 * .pi / 180, accuracy: 1e-3)
        XCTAssertEqual(wild.body.linearDamping, 0)
        XCTAssertEqual(wild.body.position, V2(2, 1))
        let ice = plan(("material", .string("ice")), ("friction", .double(0.5)))
        XCTAssertEqual([ice.shape.density, ice.shape.friction, ice.shape.restitution], [0.92, 0.5, 0.08])
        XCTAssertTrue(plan(("type", .string("sensor"))).shape.sensor)
        XCTAssertEqual(plan(("type", .string("breakable"))).breakImpulse, 1)
        XCTAssertFalse(plan(("oneWay", .bool(true))).shape.oneWay)
        XCTAssertTrue(plan(("type", .string("static")), ("oneWay", .bool(true))).shape.oneWay)
        XCTAssertEqual(plan(("collide", .bool(false))).shape.maskBits, 0)
        XCTAssertTrue(plan(("type", .string("platformer"))).body.fixedRotation)
    }

    func testShapesComeFromFramesAndCorners() throws {
        func shape(_ source: String, _ pairs: (String, Value)...) throws -> P2Geometry { P2BodyPlan.geometry(try element(source), LoomRecord(pairs: pairs), scale: 10) }
        guard case let .circle(_, radius) = try shape("Circle().frame(width: 40, height: 60)") else { return XCTFail("circle") }
        XCTAssertEqual(radius, 2)
        guard case let .box(w, h, _, _, rounding) = try shape("Rect().frame(width: 40, height: 20)") else { return XCTFail("box") }
        XCTAssertEqual([w, h, rounding], [2, 1, 0])
        guard case let .box(rw, rh, _, _, corner) = try shape("Rect().frame(width: 40, height: 20).cornerRadius(5)") else { return XCTFail("rounded") }
        XCTAssertEqual([rw, rh, corner], [1.5, 0.5, 0.5])
        guard case let .capsule(a, b, thickness) = try shape("Rect().frame(width: 20, height: 60)", ("shape", .string("capsule"))) else { return XCTFail("capsule") }
        XCTAssertEqual([a.y, b.y, thickness], [-2, 2, 1])
        guard case let .circle(_, least) = try shape("Rect().frame(width: 20, height: 60)", ("shape", .string("circle")), ("radius", .double(-5))) else { return XCTFail("radius") }
        XCTAssertEqual(least, 0.001)
    }

    func testTheClockStepsAtItsRateAndDropsWhatIsLate() throws {
        let host = try Host("Physics(gravity: [0, 0], hz: 60) { Rect().frame(width: 20, height: 20).offset(x: 50, y: 50).body(.dynamic, velocity: [60, 0]).id(\"a\") }.frame(width: 400, height: 600)")
        host.physics.tick(1.0 / 120)
        XCTAssertEqual(host.physics.stats.steps, 0)
        host.physics.tick(1.0 / 120)
        XCTAssertEqual(host.physics.stats.steps, 1)
        host.physics.tick(5)
        XCTAssertEqual(host.physics.stats.steps, 5)
        host.physics.tick(.nan)
        host.physics.tick(-1)
        XCTAssertEqual(host.physics.stats.steps, 5)
        let slow = try Host("Physics(gravity: [0, 0], hz: 60, timeScale: 0.5) { Rect().frame(width: 20, height: 20).body(.dynamic, velocity: [60, 0]) }.frame(width: 400, height: 600)")
        slow.run(1)
        XCTAssertEqual(slow.physics.stats.steps, 30)
    }

    func testEventsAreCappedAndKeepTheirOrder() throws {
        let host = try Host("""
        on collide(a, b, speed) {}
        on physicsContactBegin(a, b, impulse) {}
        on settle() {}
        on physicsSleep(id) {}
        Physics(bounds: false) {
            for i in range(20) key i { Rect().frame(width: 10, height: 10).offset(x: i * 20, y: 80).body(.dynamic).id("r\\(i)") }
            Rect().frame(width: 400, height: 20).offset(x: 0, y: 100).body(.static).id("floor")
        }.frame(width: 400, height: 600)
        """)
        while host.events.isEmpty, host.now < 2 { host.run(1.0 / 60) }
        let first = host.events
        XCTAssertEqual(first.filter { $0.hasPrefix("collide") }.count, 16)
        XCTAssertEqual(first.filter { $0.hasPrefix("physicsContactBegin") }.count, 16)
        XCTAssertTrue(first.prefix(16).allSatisfy { $0.hasPrefix("collide") })
        host.events = []
        host.run(3)
        XCTAssertEqual(host.events.last, "settle")
        XCTAssertTrue(host.frames.isEmpty)
        XCTAssertFalse(host.physics.stats.running)
    }

    func testThePointerDragsThrowsAndReports() throws {
        let host = try Host("""
        on drag(id, x, y) {}
        on drop(id, x, y, vx, vy) {}
        Physics(gravity: [0, 0]) {
            Rect().frame(width: 40, height: 40).offset(x: 80, y: 80).body(.dynamic, drag: true).id("card")
            Rect().frame(width: 40, height: 40).offset(x: 300, y: 80).body(.dynamic).id("other")
        }.frame(width: 400, height: 600)
        """)
        XCTAssertTrue(host.physics.pointerDown(at: CGPoint(x: 100, y: 96)))
        XCTAssertTrue(host.physics.holdsPointer)
        for i in 1...12 {
            XCTAssertTrue(host.physics.pointerDragged(to: CGPoint(x: 100 + i * 8, y: 96)))
            host.run(1.0 / 60)
        }
        XCTAssertGreaterThan(try host.place("card").x, 150)
        XCTAssertTrue(host.physics.pointerUp(at: CGPoint(x: 196, y: 96)))
        XCTAssertFalse(host.physics.holdsPointer)
        XCTAssertEqual(host.events.first, "drag card 108.0 96.0")
        XCTAssertTrue(host.events.last?.hasPrefix("drop card 196.0 96.0") == true)
        let released = try host.place("card").x
        host.run(0.2)
        XCTAssertGreaterThan(try host.place("card").x, released + 30)
        XCTAssertFalse(host.physics.pointerDragged(to: .zero))
        XCTAssertFalse(host.physics.pointerUp(at: .zero))
        XCTAssertFalse(host.physics.pointerDown(at: CGPoint(x: 500, y: 100)))
    }

    func testAnUntrustedDocumentGetsItsLimits() throws {
        let host = try Host("""
        Physics(gravity: [0, 0]) {
            for i in range(300) key i { Rect().frame(width: 4, height: 4).offset(x: (i % 60) * 6, y: (i / 60) * 6).body(.dynamic).joint(kind: .spring) }
        }.frame(width: 400, height: 600)
        """, trust: .untrusted)
        XCTAssertEqual(host.physics.bodies.count, 200)
        XCTAssertEqual(host.physics.stats.joints, 100)
        var clock: UInt64 = 0
        host.physics.uptimeNanoseconds = { clock += 5_000_000; return clock }
        host.run(29.0 / 60)
        XCTAssertFalse(host.physics.stats.paused)
        host.run(1.0 / 60)
        XCTAssertTrue(host.physics.stats.paused)
        XCTAssertTrue(host.frames.isEmpty)
    }

    func testABudgetIsSharedByTheContainers() throws {
        var budget = LoomEffectBudget.plugin
        (budget.bodies, budget.containers) = (3, 2)
        let host = try Host("VStack { for i in range(3) key i { Physics { Rect().frame(width: 9, height: 9).body(.dynamic) Rect().frame(width: 9, height: 9).body(.dynamic) }.frame(width: 90, height: 90) } }", budget: budget)
        XCTAssertEqual(host.physics.worlds.map(\.bodies.count), [2, 1])
        XCTAssertEqual(host.physics.worlds[1].stats.refusedBodies, 1)
    }

    func testTheSameStepsGiveTheSamePlaces() throws {
        func places() throws -> [CGPoint] {
            let host = try Host("""
            Physics(seed: 7) {
                for i in range(12) key i { Rect().frame(width: 20, height: 14).offset(x: 40 + i * 9, y: i * 24).rotation(i * 11).body(.dynamic, restitution: 0.4).id("b\\(i)") }
            }.frame(width: 300, height: 400)
            """)
            host.run(0.5)
            host.physics.perform("p2d.shake", [.int(900)])
            host.physics.perform("p2d.toss", [.string("b3")])
            host.run(1)
            return try (0..<12).map { try host.place("b\($0)") }
        }
        XCTAssertEqual(try places(), try places())
    }

    func testActionsQueriesAndSources() throws {
        let host = try Host("""
        import p2d
        state at = [0, 0] from p2d.position("a", 0)
        state tilt = 0 from p2d.angle("a", 0)
        state all = [:] from p2d.positions(0)
        on arrive(id) {}
        Physics(gravity: [0, 0]) {
            Rect().frame(width: 40, height: 40).offset(x: 80, y: 80).body(.dynamic).id("a")
            Rect().frame(width: 40, height: 40).offset(x: 280, y: 80).body(.kinematic).id("lift")
        }.frame(width: 400, height: 600)
        """)
        let p = host.physics
        p.perform("p2d.velocity", [.string("a"), .int(120), .int(0)])
        p.perform("p2d.spin", [.string("a"), .int(90)])
        p.perform("p2d.glide", [.string("lift"), .int(300), .int(200), .double(0.5)])
        host.run(0.5)
        XCTAssertEqual(try host.place("a").x, 160, accuracy: 1)
        XCTAssertEqual(try host.place("lift"), CGPoint(x: 300, y: 200))
        XCTAssertEqual(host.events, ["arrive lift"])
        XCTAssertEqual(host.runtime.value(of: "at")?.asList?.first?.asDouble ?? 0, 160, accuracy: 1)
        XCTAssertEqual(host.runtime.value(of: "tilt")?.asDouble ?? 0, 44, accuracy: 1.5)
        guard case let .record(all) = host.runtime.value(of: "all") else { return XCTFail("positions") }
        XCTAssertEqual(all["lift"]?.asList?.count, 3)
        XCTAssertEqual(p.query("p2d.pointQuery", [.int(300), .int(200)]), .string("lift"))
        XCTAssertEqual(p.query("p2d.pointQuery", [.int(20), .int(500)]), .null)
        guard case let .record(ray) = p.query("p2d.raycast", [.int(300), .int(400), .int(300), .int(100)]) else { return XCTFail("raycast") }
        XCTAssertEqual(ray["id"], .string("lift"))
        XCTAssertEqual(ray["y"]?.asDouble ?? 0, 220, accuracy: 0.5)
        XCTAssertEqual(p.query("p2d.regionQuery", [.int(0), .int(0), .int(400), .int(600)]), .list([.string("a"), .string("lift")]))
        p.perform("p2d.place", [.string("a"), .int(60), .int(70), .int(30)])
        XCTAssertEqual(try host.place("a"), CGPoint(x: 60, y: 70))
        p.perform("p2d.reset", [])
        XCTAssertEqual(try host.place("a"), CGPoint(x: 100, y: 100))
        for bad: [Value] in [[], [.string("a")], [.string("a"), .double(.nan), .double(.nan)], [.string("nobody"), .int(1), .int(1)], [.null, .null, .null]] {
            for f in LoomStandardLibrary.p2d.functions where f.name != "p2d.reset" {
                p.perform(f.name, bad)
                _ = p.query(f.name, bad)
            }
        }
        host.run(0.2)
        XCTAssertTrue(try host.place("lift").x.isFinite)
    }

    func testJointsHoldFollowAndBreak() throws {
        let host = try Host("""
        state x = 100
        on physicsBreak(id, kind, amount) {}
        Physics {
            HStack(spacing: 0) {
                Rect().frame(width: x, height: 20)
                Circle().frame(width: 20, height: 20).body(.dynamic, gravityScale: 0).joint(kind: .spring, hertz: 4).id("held")
            }
            Circle().frame(width: 20, height: 20).offset(x: 250, y: 100).body(.dynamic).joint(kind: .rope, anchor: [260, 40], max: 80, links: 6).id("chain")
            Circle().frame(width: 20, height: 20).offset(x: 350, y: 100).body(.dynamic).joint(kind: .distance, anchor: [360, 60], breakImpulse: 0.0001).id("weak")
        }.frame(width: 400, height: 600)
        """)
        XCTAssertEqual(host.physics.stats.joints, 10)
        host.run(1)
        XCTAssertTrue(host.events.contains { $0.hasPrefix("physicsBreak weak joint") })
        XCTAssertEqual(host.physics.stats.joints, 9)
        XCTAssertLessThan(try host.place("chain").y, 135)
        let container = try XCTUnwrap(host.physics.container)
        XCTAssertEqual(host.physics.chainLines(in: container).first?.points.count, 7)
        host.set("x", .int(160))
        host.run(2)
        XCTAssertEqual(try host.place("held").x, 170, accuracy: 2)
    }

    func testExtrasStayViewsWithoutABodyOnAPortableHost() throws {
        let host = try Host("""
        import p2d
        Physics {
            Circle().frame(width: 40, height: 40).body(.soft).id("soft")
            Rect().frame(width: 40, height: 40).body(.cloth, pinned: true).id("cloth")
            Text("hop").letters().id("word")
            Rect().frame(width: 10, height: 10).body(.dynamic).id("box")
        }.frame(width: 200, height: 200)
        """)
        XCTAssertEqual(host.physics.bodies.map(\.element.style.id), ["box"])
        for id in ["soft", "cloth", "word"] { XCTAssertNil(host.physics.pose(of: try XCTUnwrap(host.element(withId: id)))) }
        host.physics.perform("p2d.jump", [.string("word")])
        host.physics.perform("p2d.burst", [.int(1), .int(1)])
        host.run(2)
        XCTAssertTrue(host.frames.isEmpty)
    }

    func testRemovingTheContainerEmptiesTheWorld() throws {
        let host = try Host("state on = true\nVStack { if on { Physics { Rect().frame(width: 10, height: 10).body(.dynamic) }.frame(width: 90, height: 90) } }")
        weak var old = host.physics.world
        XCTAssertEqual(host.physics.world.bodyCount, 2)
        XCTAssertEqual(host.frames.count, 1)
        host.set("on", .bool(false))
        XCTAssertNil(old)
        XCTAssertEqual(host.physics.world.bodyCount, 0)
        XCTAssertTrue(host.frames.isEmpty)
        host.set("on", .bool(true))
        XCTAssertEqual(host.physics.world.bodyCount, 2)
        XCTAssertEqual(host.frames.count, 1)
    }
}
