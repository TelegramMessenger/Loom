import Foundation
import LoomCompiler
import LoomCore
import LoomCoreAnimation
import LoomGeometry
import LoomUI
import XCTest
@testable import Loom2D

final class PhysicsEffectsTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 10 * CGFloat(element.style.text.count), height: 16) }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class FakeLetters: LoomPhysicsLetters {
        let frames: [CGRect]
        var transforms: [P2LetterTransform]
        var isActive = true
        var endCount = 0

        init(count: Int) {
            frames = (0..<count).map { CGRect(x: CGFloat($0) * 12, y: 0, width: 10, height: 16) }
            transforms = Array(repeating: P2LetterTransform(dx: 0, dy: 0, cos: 1, sin: 0), count: count)
        }

        func setTransform(_ index: Int, _ transform: P2LetterTransform) {
            transforms[index] = transform
        }

        func end() {
            guard isActive else { return }
            isActive = false
            endCount += 1
        }
    }

    private final class Host: LoomRuntimeDelegate, LoomPhysicsHost {
        let session: LoomLayoutSession
        let trust: LoomTrust
        var effectBudget: LoomEffectBudget?
        let usesPortableEffects = true
        let physicsTheme = LoomTheme(colors: [
            "red": LoomColor.loomSRGB(red: 1, green: 0, blue: 0, alpha: 1),
            "blue": LoomColor.loomSRGB(red: 0, green: 0, blue: 1, alpha: 1),
        ], isDark: false)
        var events: [String] = []
        var pictureChanges = 0
        var now = 0.0
        var madeLetters: [FakeLetters] = []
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
                frames.deliver(at: now, ordered: true)
                update()
            }
        }

        func beginPhysicsLetters(_ element: Element) -> LoomPhysicsLetters? {
            let made = FakeLetters(count: max(0, element.style.text.filter { !$0.isWhitespace }.count))
            madeLetters.append(made)
            return made
        }

        func element(withId id: String) -> Element? {
            if runtime.root.style.id == id { return runtime.root }
            var found: Element?
            runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
            return found
        }

        func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
            let id = frames.add(maxFps: maxFps, fast: false, initialTimestamp: now, tick: tick)
            return { [frames] in frames.remove(id) }
        }
        func handlePhysics(_ name: String, _ arguments: [Value]) {
            events.append(name)
            _ = runtime.handle(name, arguments)
        }
        func physicsPictureChanged() { pictureChanges += 1 }
        func physicsPoint(_ point: CGPoint, in container: Element) -> CGPoint? { CGPoint(x: point.x - container.frame.minX, y: point.y - container.frame.minY) }
        func interactiveElement(at point: CGPoint) -> Element? { nil }
        func updateNow() { update() }
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            events.append(name)
        }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) { update() }
        func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}
    }

    func testParticleSamplePreservesRGBOrderAndFade() {
        let particles = P2Particles(limit: 4)
        particles.spawn(1, colors: [0x12AB34], random: { 0.5 }) { _ in (10, 20, 0, 0) }
        let full = particles.sample(0)
        XCTAssertEqual(full.rgb, 0x12AB34)
        XCTAssertEqual(full.alpha, 1, accuracy: 1e-6)
        particles.step(particles.life[0] - 0.3, gravity: .zero, floor: nil)
        let fading = particles.sample(0)
        XCTAssertEqual(fading.rgb, 0x12AB34)
        XCTAssertEqual(fading.alpha, 0.5, accuracy: 1e-4)
    }

    func testPortableConfettiReproducibleLimitsAndSettleOnce() throws {
        let source = """
        import p2d
        state rests = 0
        on settle() { rests += 1 }
        Physics(gravity: [0, 1200]) {
            Rect().frame(width: 20, height: 20).opacity(0)
        }.frame(width: 320, height: 240).id("world")
        """
        let first = try Host(source, trust: .app)
        let second = try Host(source, trust: .app)
        let c1 = try XCTUnwrap(first.element(withId: "world"))
        let c2 = try XCTUnwrap(second.element(withId: "world"))
        first.physics.perform("p2d.burst", [.double(100), .double(100), .double(12), .double(600), .list([.string("red"), .string("blue")])])
        second.physics.perform("p2d.burst", [.double(100), .double(100), .double(12), .double(600), .list([.string("red"), .string("blue")])])
        let s1 = first.physics.particleSamples(in: c1)
        let s2 = second.physics.particleSamples(in: c2)
        XCTAssertEqual(s1, s2)
        XCTAssertTrue(s1.allSatisfy { $0.rgb == 0xFF0000 || $0.rgb == 0x0000FF })
        XCTAssertGreaterThan(first.pictureChanges, 0)

        first.run(5.0)
        XCTAssertEqual(first.physics.portableParticleCount, 0)
        XCTAssertFalse(first.physics.stats.running)
        XCTAssertTrue(first.frames.isEmpty)
        XCTAssertNil(first.frames.nextTick(after: first.now))
        XCTAssertEqual(first.events.filter { $0 == "settle" }.count, 1)
        let steps = first.physics.stats.steps
        first.run(0.5)
        XCTAssertEqual(first.physics.stats.steps, steps)
        XCTAssertEqual(first.events.filter { $0 == "settle" }.count, 1)

        var small = LoomEffectBudget.plugin
        small.particles = 5
        let capped = try Host(source, trust: .app, budget: small)
        capped.physics.perform("p2d.confetti", [.double(100)])
        XCTAssertEqual(capped.physics.portableParticleCount, 5)
    }

    func testPortableLettersActionsLifecycleAndSingleSettle() throws {
        let host = try Host("""
        import p2d
        state rests = 0
        on settle() { rests += 1 }
        Physics(gravity: [0, 1500]) {
            Text("Hi ya").letters().id("msg")
        }.frame(width: 320, height: 240).id("world")
        """)
        XCTAssertEqual(host.physics.activePortableLetterSets, 0)
        host.physics.perform("p2d.jump", [.string("msg")])
        XCTAssertEqual(host.physics.activePortableLetterSets, 1)
        XCTAssertEqual(host.physics.portableLetterBodies, 4)
        let letters = try XCTUnwrap(host.madeLetters.first)
        XCTAssertTrue(letters.isActive)

        host.run(0.1)
        XCTAssertTrue(letters.transforms.contains { $0.dx != 0 || $0.dy != 0 })
        host.physics.perform("p2d.push", [.string("msg"), .double(10), .double(-20)])
        host.physics.perform("p2d.velocity", [.string("msg"), .double(0), .double(-80)])
        host.physics.perform("p2d.spin", [.string("msg"), .double(90)])
        host.physics.perform("p2d.toss", [.string("msg")])
        host.physics.perform("p2d.wake", [])

        host.run(7.0)
        XCTAssertEqual(host.physics.activePortableLetterSets, 0)
        XCTAssertEqual(host.physics.portableLetterBodies, 0)
        XCTAssertFalse(letters.isActive)
        XCTAssertEqual(letters.endCount, 1)
        XCTAssertFalse(host.physics.stats.running)
        XCTAssertEqual(host.events.filter { $0 == "settle" }.count, 1)

        host.run(0.5)
        XCTAssertEqual(host.events.filter { $0 == "settle" }.count, 1)
    }
    func testParticleBudgetIsSharedAcrossContainers() throws {
        var budget = LoomEffectBudget.plugin
        budget.particles = 5
        budget.containers = 2
        let host = try Host("""
        VStack {
            Physics { Rect().frame(width: 10, height: 10) }.frame(width: 100, height: 100)
            Physics { Rect().frame(width: 10, height: 10) }.frame(width: 100, height: 100)
        }
        """, budget: budget)
        let worlds = host.physics.worlds
        XCTAssertEqual(worlds.count, 2)
        for world in worlds { world.performHere("p2d.confetti", [.int(5)]) }
        XCTAssertEqual(worlds.reduce(0) { $0 + $1.portableParticleCount }, 5)
    }

}
