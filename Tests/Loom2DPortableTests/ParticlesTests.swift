import Foundation
import XCTest
@testable import Loom2D

final class ParticlesTests: XCTestCase {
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

    func testSpawnHonorsTheLimitAndCountsRandomCalls() {
        let particles = P2Particles(limit: 5)
        XCTAssertEqual(particles.count, 0)
        XCTAssertEqual(particles.limit, 5)

        var randomCalls = 0
        let random: () -> Float = {
            randomCalls += 1
            return 0.25
        }
        particles.spawn(3, colors: [0xFF0000], random: random) { i in (Float(i) * 10, Float(i) * 20, Float(i), -Float(i)) }
        XCTAssertEqual(particles.count, 3)
        XCTAssertEqual(randomCalls, 24)

        particles.spawn(4, colors: [0x00FF00], random: random) { i in (100 + Float(i), 200, 1, 2) }
        XCTAssertEqual(particles.count, 5)
        XCTAssertEqual(randomCalls, 40)

        particles.spawn(2, colors: [0x0000FF], random: random) { _ in (9, 9, 9, 9) }
        XCTAssertEqual(particles.count, 5)
        XCTAssertEqual(randomCalls, 40)
        XCTAssertEqual(particles.instance(0).px, 0)
        XCTAssertEqual(particles.instance(2).px, 20)
        XCTAssertEqual(particles.instance(3).px, 100)
        XCTAssertEqual(particles.instance(4).px, 101)

        particles.spawn(0, colors: [0xFF0000], random: random) { _ in (1, 2, 3, 4) }
        XCTAssertEqual(particles.count, 5)
        XCTAssertEqual(randomCalls, 40)
    }

    func testSpawnUsesTheDefaultOrProvidedPalette() {
        let fallback = P2Particles(limit: 2)
        fallback.spawn(1, colors: [], random: { 0 }) { _ in (0, 0, 0, 0) }
        XCTAssertEqual(fallback.instance(0).color, 0xFF303BFF)

        let custom = P2Particles(limit: 2)
        let random = sequence([0, 0, 0, 0, 0, 0, 0, 0.75])
        custom.spawn(1, colors: [0x112233, 0x445566], random: random) { _ in (0, 0, 0, 0) }
        XCTAssertEqual(custom.instance(0).color, 0xFF665544)
    }

    func testSpawnDerivesTheInitialInstanceFromRandomValues() {
        let particles = P2Particles(limit: 1)
        let random = sequence([0, 0.5, 0, 0, 0, 0.75, 0.5, 0.75])
        particles.spawn(1, colors: [], random: random) { _ in (12, 34, 5, -6) }
        XCTAssertEqual(particles.life[0], 2.4, accuracy: 1e-5)
        XCTAssertEqual(particles.maxLife[0], 2.4, accuracy: 1e-5)
        XCTAssertEqual(particles.spin[0], 0, accuracy: 1e-5)
        XCTAssertEqual(particles.flipSpeed[0], 6, accuracy: 1e-5)
        XCTAssertEqual(particles.halfW[0], 3.6, accuracy: 1e-5)
        XCTAssertEqual(particles.halfH[0], 3, accuracy: 1e-5)
        let instance = particles.instance(0)
        XCTAssertEqual(instance.px, 12)
        XCTAssertEqual(instance.py, 34)
        XCTAssertEqual(instance.axx, 3.6, accuracy: 1e-5)
        XCTAssertEqual(instance.axy, 0, accuracy: 1e-5)
        XCTAssertEqual(instance.ayx, 0, accuracy: 1e-5)
        XCTAssertEqual(instance.ayy, 3, accuracy: 1e-5)
        XCTAssertEqual(instance.shape, 1)
        XCTAssertEqual(instance.color, 0xFF552DFF)
    }

    func testSpawnChoosesShapeAndAspectFromKind() {
        let cases: [(Float, UInt32, Float, Float)] = [(0.25, 0, 3.6, 6), (0.5, 0, 2.1, 6), (0.75, 1, 3.6, 3)]
        for (kindValue, expectedShape, expectedWidth, expectedHeight) in cases {
            let particles = P2Particles(limit: 1)
            let random = sequence([0, 0, 0, 0, 0, kindValue, 0.5, 0])
            particles.spawn(1, colors: [], random: random) { _ in (0, 0, 0, 0) }
            let instance = particles.instance(0)
            XCTAssertEqual(instance.shape, expectedShape)
            XCTAssertEqual(instance.axx, expectedWidth, accuracy: 1e-5)
            XCTAssertEqual(instance.ayy, expectedHeight, accuracy: 1e-5)
            XCTAssertEqual(instance.color, 0xFF303BFF)
        }
    }

    func testStepUpdatesPositionVelocityPhaseAndTransform() {
        let particles = P2Particles(limit: 1)
        particles.spawn(1, colors: [0xFF0000], random: { 0 }) { _ in (10, 20, 3, -4) }
        let dt: Float = 0.1
        particles.step(dt, gravity: V2(0, 10), floor: nil)
        let damp: Float = 1 / (1 + 2.6 * dt)
        let phase: Float = 6 * dt
        let sway = sin(phase * 0.5) * 120
        let expectedVx = 3 * damp + sway * dt
        let expectedVy = (-4 + 10 * dt) * damp
        let angle: Float = -8 * dt
        XCTAssertEqual(particles.vx[0], expectedVx, accuracy: 1e-4)
        XCTAssertEqual(particles.vy[0], expectedVy, accuracy: 1e-4)
        XCTAssertEqual(particles.angle[0], angle, accuracy: 1e-4)
        XCTAssertEqual(particles.phase[0], phase, accuracy: 1e-4)
        XCTAssertEqual(particles.life[0], 2.4 - dt, accuracy: 1e-4)
        let instance = particles.instance(0)
        XCTAssertEqual(instance.px, 10 + expectedVx * dt, accuracy: 1e-4)
        XCTAssertEqual(instance.py, 20 + expectedVy * dt, accuracy: 1e-4)
        XCTAssertEqual(instance.axx, cos(angle) * 2.4, accuracy: 1e-4)
        XCTAssertEqual(instance.axy, sin(angle) * 2.4, accuracy: 1e-4)
        XCTAssertEqual(instance.ayx, -sin(angle) * 4 * cos(phase), accuracy: 1e-4)
        XCTAssertEqual(instance.ayy, cos(angle) * 4 * cos(phase), accuracy: 1e-4)
    }

    func testStepBouncesAtTheFloorAndDampensMotion() {
        let particles = P2Particles(limit: 1)
        particles.spawn(1, colors: [0xFF0000], random: { 0 }) { _ in (10, 99, 100, 50) }
        let dt: Float = 0.1
        particles.step(dt, gravity: .zero, floor: 100)
        let damp: Float = 1 / (1 + 2.6 * dt)
        let phase: Float = 6 * dt
        let sway = sin(phase * 0.5) * 120
        let freeVx = 100 * damp + sway * dt
        let freeVy = 50 * damp
        let instance = particles.instance(0)
        XCTAssertEqual(instance.px, 10 + freeVx * dt, accuracy: 1e-4)
        XCTAssertEqual(instance.py, 96, accuracy: 1e-5)
        XCTAssertEqual(particles.vx[0], freeVx * 0.5, accuracy: 1e-4)
        XCTAssertEqual(particles.vy[0], -abs(freeVy) * 0.15, accuracy: 1e-4)
        XCTAssertEqual(particles.spin[0], -4, accuracy: 1e-4)
        XCTAssertEqual(particles.flipSpeed[0], 3.6, accuracy: 1e-4)
        XCTAssertEqual(particles.angle[0], -0.8, accuracy: 1e-4)
        XCTAssertEqual(particles.phase[0], phase, accuracy: 1e-4)
    }

    func testFadeAndLifetimeRemoveParticlesBySwappingTheLastSlot() {
        let particles = P2Particles(limit: 4)
        particles.spawn(1, colors: [0xFF0000], random: { 0 }) { _ in (10, 20, 0, 0) }
        particles.spawn(1, colors: [0x0000FF], random: { 0.5 }) { _ in (200, 30, 0, 0) }
        XCTAssertEqual(particles.count, 2)
        XCTAssertEqual(particles.instance(0).color, 0xFF0000FF)
        XCTAssertEqual(particles.instance(1).color, 0xFFFF0000)

        particles.step(2.1, gravity: .zero, floor: nil)
        XCTAssertEqual(particles.count, 2)
        let faded = particles.instance(0)
        let alpha = Int((faded.color >> 24) & 0xFF)
        let red = Int(faded.color & 0xFF)
        XCTAssertTrue((126...128).contains(alpha))
        XCTAssertTrue(abs(red - alpha) <= 1)
        XCTAssertEqual((faded.color >> 8) & 0xFFFF, 0)
        XCTAssertEqual(particles.instance(1).color, 0xFFFF0000)

        particles.step(0.4, gravity: .zero, floor: nil)
        XCTAssertEqual(particles.count, 1)
        let survivor = particles.instance(0)
        XCTAssertEqual(survivor.color, 0xFFFF0000)
        XCTAssertEqual(survivor.shape, 0)
        XCTAssertNotEqual(survivor.px, 200)
        XCTAssertEqual(particles.life[0], 0.7, accuracy: 1e-4)
    }

    func testClearRemovesParticlesAndAllowsSpawnToReuseSlots() {
        let particles = P2Particles(limit: 4)
        let random = seeded(7)
        particles.spawn(3, colors: [0xFF0000], random: random) { i in (Float(i), 0, 0, 0) }
        XCTAssertEqual(particles.count, 3)

        particles.clear()
        XCTAssertEqual(particles.count, 0)
        particles.spawn(1, colors: [0x0000FF], random: seeded(11)) { _ in (42, 43, 0, 0) }
        XCTAssertEqual(particles.count, 1)
        let recycled = particles.instance(0)
        XCTAssertEqual(recycled.px, 42)
        XCTAssertEqual(recycled.py, 43)
        XCTAssertEqual(recycled.color, 0xFFFF0000)
    }

    func testParticleGrowthPreservesEarlierSlotsAndHonorsTheLimit() {
        let particles = P2Particles(limit: 128)
        particles.spawn(64, colors: [0xFF0000], random: { 0.1 }) { i in (Float(i), 7, 1, 2) }
        particles.spawn(1, colors: [0x0000FF], random: { 0.5 }) { _ in (70, 8, 3, 4) }
        XCTAssertEqual(particles.count, 65)
        XCTAssertEqual(particles.capacity, 128)
        XCTAssertEqual(particles.instance(0).color, 0xFF0000FF)
        XCTAssertEqual(particles.instance(64).color, 0xFFFF0000)
        particles.step(1 / 60, gravity: .zero, floor: nil)
        XCTAssertEqual(particles.count, 65)
        XCTAssertEqual(particles.instance(0).color, 0xFF0000FF)
        XCTAssertEqual(particles.instance(64).color, 0xFFFF0000)
        particles.spawn(127, colors: [0xFF0000], random: { 0.1 }) { i in (Float(i), 7, 1, 2) }
        XCTAssertEqual(particles.count, 128)
        XCTAssertEqual(particles.instance(64).color, 0xFFFF0000)
        XCTAssertEqual(particles.instance(65).color, 0xFF0000FF)
        particles.step(1 / 60, gravity: .zero, floor: nil)
        XCTAssertEqual(particles.count, 128)
        XCTAssertEqual(particles.instance(0).color, 0xFF0000FF)
        XCTAssertEqual(particles.instance(64).color, 0xFFFF0000)
    }

    func testGrowthPreservesLiveParticleStateAcrossRepeatedGrowth() {
        let particles = P2Particles(limit: 300)
        particles.spawn(64, colors: [0xFF0000], random: { 0.1 }) { i in (Float(i), 7, 1, 2) }
        XCTAssertEqual(particles.capacity, 64)
        XCTAssertEqual(particles.life[0], 2.56, accuracy: 1e-5)
        XCTAssertEqual(particles.maxLife[0], 2.56, accuracy: 1e-5)
        XCTAssertEqual(particles.px[0], 0)
        XCTAssertEqual(particles.py[0], 7)
        XCTAssertEqual(particles.color[0], 0xFF0000FF)

        particles.spawn(1, colors: [0x0000FF], random: { 0.5 }) { _ in (70, 8, 3, 4) }
        XCTAssertEqual(particles.capacity, 128)
        XCTAssertEqual(particles.count, 65)
        let expectedAngle: Float = 0.1 * 2 * Float.pi
        for i in 0..<64 {
            XCTAssertEqual(particles.life[i], 2.56, accuracy: 1e-5)
            XCTAssertEqual(particles.maxLife[i], 2.56, accuracy: 1e-5)
            XCTAssertEqual(particles.px[i], Float(i))
            XCTAssertEqual(particles.py[i], 7)
            XCTAssertEqual(particles.vx[i], 1)
            XCTAssertEqual(particles.vy[i], 2)
            XCTAssertEqual(particles.angle[i], expectedAngle, accuracy: 1e-5)
            XCTAssertEqual(particles.spin[i], -6.4, accuracy: 1e-5)
            XCTAssertEqual(particles.phase[i], expectedAngle, accuracy: 1e-5)
            XCTAssertEqual(particles.flipSpeed[i], 7, accuracy: 1e-5)
            XCTAssertEqual(particles.halfW[i], 2.64, accuracy: 1e-5)
            XCTAssertEqual(particles.halfH[i], 4.4, accuracy: 1e-5)
            XCTAssertEqual(particles.color[i], 0xFF0000FF)
            XCTAssertEqual(particles.shape[i], 0)
        }
        XCTAssertEqual(particles.life[64], 3.2, accuracy: 1e-5)
        XCTAssertEqual(particles.maxLife[64], 3.2, accuracy: 1e-5)
        XCTAssertEqual(particles.px[64], 70)
        XCTAssertEqual(particles.py[64], 8)
        XCTAssertEqual(particles.vx[64], 3)
        XCTAssertEqual(particles.vy[64], 4)
        XCTAssertEqual(particles.halfW[64], 2.1, accuracy: 1e-5)
        XCTAssertEqual(particles.halfH[64], 6, accuracy: 1e-5)
        XCTAssertEqual(particles.color[64], 0xFFFF0000)

        let firstStep: Float = 0.1
        particles.step(firstStep, gravity: .zero, floor: nil)
        XCTAssertEqual(particles.count, 65)
        XCTAssertEqual(particles.life[0], 2.56 - firstStep, accuracy: 1e-5)
        XCTAssertEqual(particles.life[64], 3.2 - firstStep, accuracy: 1e-5)
        let preservedLife = (0..<65).map { particles.life[$0] }
        let preservedMaxLife = (0..<65).map { particles.maxLife[$0] }
        let preservedPx = (0..<65).map { particles.px[$0] }
        let preservedPy = (0..<65).map { particles.py[$0] }
        let preservedVx = (0..<65).map { particles.vx[$0] }
        let preservedVy = (0..<65).map { particles.vy[$0] }
        let preservedAngle = (0..<65).map { particles.angle[$0] }
        let preservedColor = (0..<65).map { particles.color[$0] }
        let preservedShape = (0..<65).map { particles.shape[$0] }

        particles.spawn(64, colors: [0x00FF00], random: { 0.25 }) { i in (100 + Float(i), 9, 5, 6) }
        XCTAssertEqual(particles.capacity, 256)
        XCTAssertEqual(particles.count, 129)
        for i in 0..<65 {
            XCTAssertEqual(particles.life[i], preservedLife[i])
            XCTAssertEqual(particles.maxLife[i], preservedMaxLife[i])
            XCTAssertEqual(particles.px[i], preservedPx[i])
            XCTAssertEqual(particles.py[i], preservedPy[i])
            XCTAssertEqual(particles.vx[i], preservedVx[i])
            XCTAssertEqual(particles.vy[i], preservedVy[i])
            XCTAssertEqual(particles.angle[i], preservedAngle[i])
            XCTAssertEqual(particles.color[i], preservedColor[i])
            XCTAssertEqual(particles.shape[i], preservedShape[i])
        }
        XCTAssertEqual(particles.px[65], 100)
        XCTAssertEqual(particles.py[65], 9)
        XCTAssertEqual(particles.color[65], 0xFF00FF00)
        XCTAssertEqual(particles.life[65], 2.8, accuracy: 1e-5)

        particles.step(firstStep, gravity: .zero, floor: nil)
        XCTAssertEqual(particles.count, 129)
        XCTAssertEqual(particles.life[0], preservedLife[0] - firstStep, accuracy: 1e-5)
        XCTAssertEqual(particles.life[64], preservedLife[64] - firstStep, accuracy: 1e-5)
        XCTAssertEqual(particles.life[65], 2.8 - firstStep, accuracy: 1e-5)
    }

    func testGrowthPreservesNormalExpiryAndSwapRemoval() {
        let particles = P2Particles(limit: 128)
        particles.spawn(64, colors: [0xFF0000], random: { 0 }) { i in (Float(i), 0, 0, 0) }
        particles.spawn(1, colors: [0x0000FF], random: { 0.5 }) { _ in (64, 0, 0, 0) }
        XCTAssertEqual(particles.capacity, 128)
        XCTAssertEqual(particles.count, 65)
        XCTAssertEqual(particles.life[0], 2.4, accuracy: 1e-5)
        XCTAssertEqual(particles.life[64], 3.2, accuracy: 1e-5)

        particles.step(2.0, gravity: .zero, floor: nil)
        XCTAssertEqual(particles.count, 65)
        XCTAssertEqual(particles.life[0], 0.4, accuracy: 1e-5)
        XCTAssertEqual(particles.life[64], 1.2, accuracy: 1e-5)

        particles.step(0.5, gravity: .zero, floor: nil)
        XCTAssertEqual(particles.count, 1)
        XCTAssertEqual(particles.instance(0).color, 0xFFFF0000)
        XCTAssertEqual(particles.life[0], 0.7, accuracy: 1e-5)
    }
}
