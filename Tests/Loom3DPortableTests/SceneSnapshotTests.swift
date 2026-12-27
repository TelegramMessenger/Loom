@testable import Loom3D
@testable import Loom3DPhysics
import LoomCore
import LoomSIMD
import XCTest

final class SceneSnapshotTests: XCTestCase {
    private func requests(_ stage: SceneStage, steps: Int) throws -> [Int] {
        let physics = try XCTUnwrap(stage.physics)
        return (0..<steps).map { _ in
            let asked = physics.world.snapshotCount, done = physics.world.stepCount
            stage.step(1 / 60)
            XCTAssertEqual(physics.world.stepCount, done + 1)
            return physics.world.snapshotCount - asked
        }
    }

    func testAFieldAsksForTheWorldOnceInAStep() throws {
        let boxes = (0..<120).map { "Mesh(.box).size(0.5).position([\($0 % 12 - 6), 3, \($0 / 12 - 5)]).body3d(.dynamic).id(\"b\($0)\")" }
        let stage = try SceneStage(nodes: boxes.joined(separator: "\n"))
        let physics = try XCTUnwrap(stage.physics)
        physics.fields = LoomPhysicsField.parse(.list([.record(LoomRecord(["case": .string("wind"), "vector": .list([.double(4), .double(0), .double(0)])]))]), dimensions: 3)
        XCTAssertEqual(physics.fields.count, 1)
        stage.step(1 / 60)
        XCTAssertEqual(try requests(stage, steps: 20), Array(repeating: 1, count: 20))
        for index in 0..<120 {
            XCTAssertGreaterThan(physics.world.linearVelocity(try stage.node("b\(index)").body).x, 0.5)
        }
    }

    func testPlatformsAskForTheWorldOnceInAStep() throws {
        let platforms = (0..<40).map { "Mesh(.box).size([0.8, 0.2, 0.8]).position([\($0 % 8), lift, \($0 / 8)]).animation(1).body3d(.kinematic).id(\"p\($0)\")" }
        let stage = try SceneStage(nodes: platforms.joined(separator: "\n"), states: "state lift = 0")
        try stage.set("lift", .int(4))
        stage.step(1 / 60)
        XCTAssertEqual(try requests(stage, steps: 20), Array(repeating: 1, count: 20))
        stage.run(2, rate: 60)
        for index in 0..<40 {
            XCTAssertEqual(try XCTUnwrap(stage.physics).world.position(try stage.node("p\(index)").body).y, 4, accuracy: 0.01)
        }
    }
}
