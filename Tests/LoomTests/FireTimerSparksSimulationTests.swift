import XCTest
@testable import LoomCoreAnimation
import LoomGeometry

final class FireTimerSparksSimulationTests: XCTestCase {
    func testInitialAdvanceSpawnsOneParticleAndOpacityDecaysQuadratically() {
        var simulation = LoomFireTimerSparksSimulation()
        simulation.advance(
            time: 1.0,
            head: LoomPoint(x: 10, y: 20),
            angle: .pi / 2,
            random: { _ in 40 },
            speedRandom: { 0 }
        )
        XCTAssertEqual(simulation.particles.count, 1)
        let spark = simulation.particles[0]
        XCTAssertEqual(spark.position, LoomPoint(x: 10, y: 20))
        XCTAssertEqual(spark.velocity.x, 6.0, accuracy: 1e-6)
        XCTAssertEqual(spark.velocity.y, 0.0, accuracy: 1e-6)
        XCTAssertEqual(spark.lifetime, 0.8, accuracy: 1e-6)
        XCTAssertEqual(spark.opacity(at: 1.0), 1.0, accuracy: 1e-6)
        XCTAssertEqual(spark.opacity(at: 1.4), 0.25, accuracy: 1e-6)
        XCTAssertEqual(spark.opacity(at: 2.0), 0.0, accuracy: 1e-6)
    }

    func testStepClampingAndExpiration() {
        var simulation = LoomFireTimerSparksSimulation()
        simulation.advance(time: 0.0, head: LoomPoint(x: 0, y: 0), angle: .pi / 2, random: { _ in 40 }, speedRandom: { 0 })
        XCTAssertEqual(simulation.particles.count, 1)
        simulation.advance(time: 0.5, head: LoomPoint(x: 5, y: 5), angle: .pi / 2, random: { _ in 40 }, speedRandom: { 0 })
        XCTAssertEqual(simulation.particles.count, 4)
        simulation.advance(time: 2.0, head: LoomPoint(x: 0, y: 0), angle: .pi / 2, random: { _ in 40 }, speedRandom: { 0 })
        XCTAssertEqual(simulation.particles.count, 3)
        for spark in simulation.particles {
            XCTAssertEqual(spark.birth, 2.0)
        }
    }
}
