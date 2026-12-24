import Foundation
import LoomCore
import LoomUI
import XCTest
@testable import Loom2D

final class ConfettiTests: XCTestCase {
    private func sequence(_ values: [Float]) -> () -> Float {
        var index = 0
        return {
            let value = values[index % values.count]
            index += 1
            return value
        }
    }

    private func seeded(_ seed: UInt32) -> () -> Float {
        var state = seed
        return {
            state = state &* 1664525 &+ 1013904223
            return Float(state >> 8) / Float(1 << 24)
        }
    }

    func testConfettiCountsKeepTheirDefaultsAndBounds() {
        XCTAssertEqual(P2Confetti.burstCount, 80)
        XCTAssertEqual(P2Confetti.confettiCount, 150)
        XCTAssertEqual(P2Confetti.maxCount, 6000)
        XCTAssertEqual(P2Confetti.count([], at: 2, fallback: P2Confetti.burstCount), 80)
        XCTAssertEqual(P2Confetti.count([], at: 0, fallback: P2Confetti.confettiCount), 150)
        XCTAssertEqual(P2Confetti.count([.int(300), .int(400), .int(7)], at: 2, fallback: 80), 7)
        XCTAssertEqual(P2Confetti.count([.double(120.5)], at: 0, fallback: 150), 120)
        XCTAssertEqual(P2Confetti.count([.double(5999.75)], at: 0, fallback: 150), 5999)
        XCTAssertEqual(P2Confetti.count([.int(6001)], at: 0, fallback: 150), 6000)
        XCTAssertEqual(P2Confetti.count([.int(1_000_000_000)], at: 0, fallback: 150), 6000)
        XCTAssertEqual(P2Confetti.count([.int(0)], at: 0, fallback: 150), 1)
        XCTAssertEqual(P2Confetti.count([.int(-9)], at: 0, fallback: 150), 1)
        XCTAssertEqual(P2Confetti.count([.double(0.4)], at: 0, fallback: 150), 1)
        XCTAssertEqual(P2Confetti.count([.bool(true)], at: 0, fallback: 150), 1)
        XCTAssertEqual(P2Confetti.count([.string("7")], at: 0, fallback: 150), 7)
        XCTAssertEqual(P2Confetti.count([.double(.nan)], at: 0, fallback: 150), 150)
        XCTAssertEqual(P2Confetti.count([.double(.infinity)], at: 0, fallback: 150), 150)
        XCTAssertEqual(P2Confetti.count([.string("x")], at: 0, fallback: 150), 150)
        XCTAssertEqual(P2Confetti.count([.null], at: 0, fallback: 150), 150)
    }

    func testBurstPowerKeepsItsDefaultsAndBounds() {
        XCTAssertEqual(P2Confetti.defaultBurstPower, 900)
        XCTAssertEqual(P2Confetti.maxPower, 5000)
        XCTAssertEqual(P2Confetti.burstPower([]), 900)
        XCTAssertEqual(P2Confetti.burstPower([.null, .null, .null, .double(2500)]), 2500)
        XCTAssertEqual(P2Confetti.burstPower([.null, .null, .null, .double(0)]), 0)
        XCTAssertEqual(P2Confetti.burstPower([.null, .null, .null, .double(-4)]), 0)
        XCTAssertEqual(P2Confetti.burstPower([.null, .null, .null, .double(1e9)]), 5000)
        XCTAssertEqual(P2Confetti.burstPower([.null, .null, .null, .string("3000")]), 3000)
        XCTAssertEqual(P2Confetti.burstPower([.null, .null, .null, .double(.nan)]), 900)
        XCTAssertEqual(P2Confetti.burstPower([.null, .null, .null, .string("x")]), 900)
    }

    func testBurstPointNeedsFiniteNumbers() {
        XCTAssertNil(P2Confetti.point([], at: 0))
        XCTAssertNil(P2Confetti.point([.double(.nan)], at: 0))
        XCTAssertNil(P2Confetti.point([.double(.infinity)], at: 0))
        XCTAssertNil(P2Confetti.point([.string("x")], at: 0))
        XCTAssertNil(P2Confetti.point([.null], at: 0))
        XCTAssertEqual(P2Confetti.point([.int(12)], at: 0), 12)
        XCTAssertEqual(P2Confetti.point([.null, .double(-3.5)], at: 1), -3.5)
        XCTAssertEqual(P2Confetti.point([.double(1e9)], at: 0), 1e9)
    }

    func testParticleLimitsFollowTrustAndBudget() {
        XCTAssertEqual(Loom2D.maxParticles[.untrusted], 300)
        XCTAssertEqual(Loom2D.maxParticles[.user], 2000)
        XCTAssertEqual(Loom2D.maxParticles[.app], 6000)
        XCTAssertEqual(Loom2D.particleLimit(trust: .untrusted, budget: nil), 300)
        XCTAssertEqual(Loom2D.particleLimit(trust: .user, budget: nil), 2000)
        XCTAssertEqual(Loom2D.particleLimit(trust: .app, budget: nil), 6000)
        XCTAssertEqual(Loom2D.particleLimit(trust: .app, budget: .plugin), 300)
        XCTAssertEqual(Loom2D.particleLimit(trust: .untrusted, budget: .plugin), 300)
        var small = LoomEffectBudget.plugin
        small.particles = 12
        XCTAssertEqual(Loom2D.particleLimit(trust: .app, budget: small), 12)
    }

    func testBurstGenerationKeepsTheRandomOrderAndIsReproducible() {
        var calls = 0
        let still: () -> Float = {
            calls += 1
            return 0.5
        }
        let aimed = P2Confetti.burst(x: 10, y: 20, power: 900, random: still)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(aimed.x, 10)
        XCTAssertEqual(aimed.y, 20)
        XCTAssertEqual(aimed.vx, 0, accuracy: 1e-4)
        XCTAssertEqual(aimed.vy, -652.5, accuracy: 1e-2)
        let fast = P2Confetti.burst(x: 0, y: 0, power: 1000, random: { 1 })
        XCTAssertEqual(fast.vx, cos(-Float.pi / 2 + 0.9) * 1000, accuracy: 1e-3)
        XCTAssertEqual(fast.vy, sin(-Float.pi / 2 + 0.9) * 1000, accuracy: 1e-3)
        let slow = P2Confetti.burst(x: 0, y: 0, power: 1000, random: { 0 })
        XCTAssertEqual(slow.vx, cos(-Float.pi / 2 - 0.9) * 450, accuracy: 1e-3)
        XCTAssertEqual(slow.vy, sin(-Float.pi / 2 - 0.9) * 450, accuracy: 1e-3)
        let ordered = P2Confetti.burst(x: 0, y: 0, power: 1000, random: sequence([0.2, 0.8]))
        let expectedAngle = -Float.pi / 2 + (Float(0.2) - 0.5) * 1.8
        let expectedSpeed: Float = 1000 * (0.45 + Float(0.8) * 0.55)
        XCTAssertEqual(ordered.vx, cos(expectedAngle) * expectedSpeed, accuracy: 1e-3)
        XCTAssertEqual(ordered.vy, sin(expectedAngle) * expectedSpeed, accuracy: 1e-3)
        let first = P2Confetti.burst(x: 3, y: 4, power: 1234, random: seeded(7))
        let second = P2Confetti.burst(x: 3, y: 4, power: 1234, random: seeded(7))
        XCTAssertEqual(first.x, second.x)
        XCTAssertEqual(first.y, second.y)
        XCTAssertEqual(first.vx, second.vx)
        XCTAssertEqual(first.vy, second.vy)
        let different = P2Confetti.burst(x: 3, y: 4, power: 1234, random: seeded(8))
        XCTAssertNotEqual(first.vx, different.vx)
    }

    func testConfettiGenerationSpawnsAboveTheTopAndIsReproducible() {
        var calls = 0
        let quarter: () -> Float = {
            calls += 1
            return 0.25
        }
        let piece = P2Confetti.confetti(width: 200, random: quarter)
        XCTAssertEqual(calls, 4)
        XCTAssertEqual(piece.x, 50)
        XCTAssertEqual(piece.y, -40)
        XCTAssertEqual(piece.vx, -50)
        XCTAssertEqual(piece.vy, 150)
        let three = P2Confetti.confetti(width: 80, random: { 0.75 })
        XCTAssertEqual(three.x, 60)
        XCTAssertEqual(three.y, -100)
        XCTAssertEqual(three.vx, 50)
        XCTAssertEqual(three.vy, 250)
        let zero = P2Confetti.confetti(width: 0, random: { 0 })
        XCTAssertEqual(zero.x, 0)
        XCTAssertEqual(zero.y, -10)
        XCTAssertEqual(zero.vx, -100)
        XCTAssertEqual(zero.vy, 100)
        let first = P2Confetti.confetti(width: 320, random: sequence([0.1, 0.9, 0.3, 0.7]))
        let second = P2Confetti.confetti(width: 320, random: sequence([0.1, 0.9, 0.3, 0.7]))
        XCTAssertEqual(first.x, second.x)
        XCTAssertEqual(first.y, second.y)
        XCTAssertEqual(first.vx, second.vx)
        XCTAssertEqual(first.vy, second.vy)
        XCTAssertEqual(first.x, 32, accuracy: 1e-5)
        XCTAssertEqual(first.y, -118, accuracy: 1e-4)
        XCTAssertEqual(first.vx, -40, accuracy: 1e-4)
        XCTAssertEqual(first.vy, 240, accuracy: 1e-4)
    }

    func testPaletteTakesAtMostEightResolvedThemeColors() {
        let theme = LoomTheme(colors: ["red": LoomColor.loomSRGB(red: 1, green: 0, blue: 0, alpha: 1),
                                       "green": LoomColor.loomSRGB(red: 0, green: 1, blue: 0, alpha: 1)], isDark: false)
        XCTAssertEqual(P2Confetti.palette(.null, theme: theme), [])
        XCTAssertEqual(P2Confetti.palette(.string("red"), theme: theme), [])
        XCTAssertEqual(P2Confetti.palette(.list([.int(3), .string("red"), .bool(true), .string("green")]), theme: theme), [0xFF0000, 0x00FF00])
        let many = P2Confetti.palette(.list(Array(repeating: Value.string("red"), count: 12)), theme: theme)
        XCTAssertEqual(many, Array(repeating: 0xFF0000, count: 8))
    }
}
