@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ParticlesTests: XCTestCase {
    private let size = CGSize(width: 100, height: 100)

    private func open(_ arguments: String) throws -> Screen {
        let screen = try Screen(document: try LoomCompiler.compile("""
        state on = true
        on halt(v) { on = !v }
        VStack(spacing: 0) {
            Particles(playing: on, \(arguments)).frame(width: 100, height: 100)
        }
        """), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func element(_ screen: Screen) throws -> Element {
        try XCTUnwrap(screen.hit(CGPoint(x: 1, y: 1)) { $0.kind == .particles }).element
    }

    @discardableResult
    private func step(_ screen: Screen, _ time: Double) throws -> Particles {
        screen.frame(size, scale: 1, time: time)
        return Particles.of(try element(screen))
    }

    private func more(_ screen: Screen, _ time: Double) throws -> Bool {
        try Particles.of(element(screen)).update(element(screen), Palette(file: nil, name: "Day"), time, in: size)
    }

    func testParticlesAreBornAndDieWithTheClock() throws {
        let screen = try open("birthRate: 10, lifetime: 1, velocity: 0")
        XCTAssertEqual(try step(screen, 0).sparks.count, 1)
        XCTAssertEqual(try step(screen, 0.55).sparks.count, 6)
        XCTAssertEqual(try step(screen, 3).sparks.count, 10)
    }

    func testTheSameClockGivesTheSameParticles() throws {
        let arguments = "birthRate: 20, lifetime: 1.5, lifetimeRange: 0.5, velocity: 30, velocityRange: 10, emissionRange: 360, spin: 90, scaleRange: 0.3, colorRange: 0.2, alphaRange: 0.2"
        let walked = try open(arguments), jumped = try open(arguments)
        for time in stride(from: 0.0, through: 3, by: 1.0 / 60) { try step(walked, time) }
        let sparks = try step(jumped, 3).sparks
        XCTAssertFalse(sparks.isEmpty)
        XCTAssertEqual(try step(walked, 3).sparks, sparks)
    }

    func testParticlesFlyAlongTheirDirection() throws {
        let right = try step(try open("birthRate: 1, lifetime: 2, velocity: 100, direction: 0"), 0.5).sparks
        XCTAssertEqual(right.count, 1)
        XCTAssertEqual(right[0].x, 100, accuracy: 1e-9)
        XCTAssertEqual(right[0].y, 50, accuracy: 1e-9)
        let up = try step(try open("birthRate: 1, lifetime: 2, velocity: 100"), 0.5).sparks
        XCTAssertEqual(up[0].x, 50, accuracy: 1e-9)
        XCTAssertEqual(up[0].y, 0, accuracy: 1e-9)
        let falling = try step(try open("birthRate: 1, lifetime: 2, velocity: 0, yAcceleration: 100, scaleSpeed: -1"), 0.5).sparks
        XCTAssertEqual(falling[0].y, 62.5, accuracy: 1e-9)
        XCTAssertEqual(falling[0].scale, 0.5, accuracy: 1e-9)
    }

    func testColoursAndAlphaFollowTheLifetime() throws {
        let blend = try step(try open("birthRate: 1, lifetime: 2, colors: [\"#ff0000\", \"#0000ff\"]"), 1).sparks
        XCTAssertEqual(blend[0].ink.r, 0.5, accuracy: 0.01)
        XCTAssertEqual(blend[0].ink.b, 0.5, accuracy: 0.01)
        let fading = try step(try open("birthRate: 1, lifetime: 2, alphaSpeed: -1"), 0.25).sparks
        XCTAssertEqual(fading[0].ink.a, 0.75, accuracy: 1e-9)
    }

    func testTheEmitterAreaShapesWhereParticlesStart() throws {
        let line = try step(try open("birthRate: 50, lifetime: 1, velocity: 0, shape: \"line\", width: 0.5"), 0.9).sparks
        XCTAssertGreaterThan(line.count, 20)
        XCTAssertTrue(line.allSatisfy { $0.y == 50 && $0.x >= 25 && $0.x <= 75 })
        XCTAssertGreaterThan(Set(line.map(\.x)).count, 10)
        let box = try step(try open("birthRate: 50, lifetime: 1, velocity: 0, shape: \"rectangle\", mode: \"outline\""), 0.9).sparks
        XCTAssertTrue(box.allSatisfy { $0.x == 0 || $0.x == 100 || $0.y == 0 || $0.y == 100 })
    }

    func testFramesAreRequestedOnlyWhileParticlesLiveOrAreBorn() throws {
        let screen = try open("birthRate: 10, lifetime: 1, velocity: 0, duration: 0.5")
        XCTAssertTrue(try more(screen, 0.4))
        XCTAssertTrue(try more(screen, 1))
        XCTAssertFalse(try more(screen, 1.6))
        XCTAssertTrue(try step(screen, 1.6).sparks.isEmpty)
        let steady = try open("birthRate: 0, lifetime: 1")
        XCTAssertFalse(try more(steady, 0))
    }

    func testPausingStopsBirthsAndResumingContinues() throws {
        let screen = try open("birthRate: 10, lifetime: 1, velocity: 0")
        XCTAssertEqual(try step(screen, 0.55).sparks.count, 6)
        screen.send("halt", [.bool(true)])
        XCTAssertEqual(try step(screen, 0.55).sparks.count, 6)
        XCTAssertTrue(try more(screen, 0.8))
        XCTAssertFalse(try more(screen, 5))
        XCTAssertTrue(try step(screen, 5).sparks.isEmpty)
        screen.send("halt", [.bool(false)])
        XCTAssertEqual(try step(screen, 5).sparks.count, 0)
        XCTAssertEqual(try step(screen, 5.2).sparks.count, 2)
    }

    func testTheLiveParticleCountIsBounded() throws {
        let sparks = try step(try open("birthRate: 100000, lifetime: 10"), 20).sparks
        XCTAssertGreaterThan(sparks.count, 0)
        XCTAssertLessThanOrEqual(Double(sparks.count), Particles.most)
    }
}
