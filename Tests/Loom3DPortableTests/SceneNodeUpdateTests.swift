@testable import Loom3D
import LoomCore
import LoomSIMD
import XCTest

final class SceneNodeUpdateTests: XCTestCase {
    private struct Dice {
        var state: UInt64
        mutating func roll(_ sides: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(sides))
        }
    }

    private struct Item {
        var id: Int
        var parent: Int
        var shape: Int
        var place: [Int]
        var turn: [Int]
        var scale: Int
        var size: [Int]
        var visible: Bool

        init(id: Int, _ dice: inout Dice) {
            self.id = id
            parent = dice.roll(4)
            shape = dice.roll(3)
            place = (0..<3).map { _ in dice.roll(41) - 20 }
            turn = (0..<3).map { _ in dice.roll(360) }
            scale = 1 + dice.roll(4)
            size = (0..<3).map { _ in 1 + dice.roll(5) }
            visible = dice.roll(5) > 0
        }

        var value: Value {
            func list(_ numbers: [Int]) -> Value { .list(numbers.map { .double(Double($0) / 2) }) }
            return .record([
                "id": .string("n\(id)"), "parent": .int(parent), "shape": .int(shape), "place": list(place),
                "turn": list(turn), "scale": .double(Double(scale) / 2), "size": list(size), "visible": .bool(visible)
            ])
        }
    }

    private static let shapes = [Primitives.box(), Primitives.sphere(), Primitives.plane()]

    private static let source = """
    state items = []
    state lift = 0
    Scene3D(camera: .perspective(position: [0, 8, 12], target: [0, 0, 0])) {
        for g in range(4) key g {
            Group {
                for n in filter(items, n => n.parent == g && n.shape == 0) key n.id {
                    Mesh(.box).position(n.place).rotation(n.turn).scale(n.scale).size(n.size).visible(n.visible).id(n.id)
                }
                for n in filter(items, n => n.parent == g && n.shape == 1) key n.id {
                    Mesh(.sphere).position(n.place).rotation(n.turn).scale(n.scale).size(n.size).visible(n.visible).id(n.id)
                }
                for n in filter(items, n => n.parent == g && n.shape == 2) key n.id {
                    Mesh(.plane).position(n.place).rotation(n.turn).scale(n.scale).size(n.size).visible(n.visible).id(n.id)
                }
            }.position([g * 3, lift, 0]).rotation([0, g * 30, 0]).visible(g != 3 || lift < 4).id("g\\(g)")
        }
    }.frame(height: 300)
    """

    private func stage(_ items: [Item], lift: Int) throws -> SceneStage {
        let stage = try SceneStage(Self.source)
        try show(items, lift: lift, on: stage)
        return stage
    }

    private func show(_ items: [Item], lift: Int, on stage: SceneStage) throws {
        try stage.set("lift", .int(lift))
        try stage.set("items", .list(items.map(\.value)))
        stage.step()
    }

    private func check(_ items: [Item], lift: Int, on stage: SceneStage, against fresh: SceneStage, step: Int) throws {
        XCTAssertEqual(stage.scene.nodes.count, items.count + 4, "step \(step)")
        for item in items {
            let node = try stage.node("n\(item.id)"), other = try fresh.node("n\(item.id)"), group = try stage.node("g\(item.parent)")
            let shown = item.visible && (item.parent != 3 || lift < 4), about = "step \(step), node \(item.id)"
            func half(_ numbers: [Int]) -> F3 { F3(Float(numbers[0]), Float(numbers[1]), Float(numbers[2])) / 2 }
            let world = group.world * M3D.trs(half(item.place), half(item.turn), F3(repeating: Float(item.scale) / 2))
            XCTAssertEqual(node.kind, .mesh, about)
            XCTAssertEqual(node.shown, shown, about)
            XCTAssertEqual(node.hasBounds, shown, about)
            XCTAssertTrue(node.mesh === other.mesh, about)
            XCTAssertTrue(node.world == other.world && node.world == world, about)
            let shape = Self.shapes[item.shape]
            XCTAssertEqual(node.mesh?.triangles, shape.triangles, about)
            XCTAssertEqual(node.mesh?.lo, shape.lo, about)
            XCTAssertEqual(node.mesh?.hi, shape.hi, about)
            guard shown else { continue }
            XCTAssertEqual(node.lo, other.lo, about)
            XCTAssertEqual(node.hi, other.hi, about)
            for corner in 0..<8 {
                let point = F3(corner & 1 == 0 ? shape.lo.x : shape.hi.x, corner & 2 == 0 ? shape.lo.y : shape.hi.y, corner & 4 == 0 ? shape.lo.z : shape.hi.z)
                let at = world * F4(point * half(item.size), 1)
                for axis in 0..<3 {
                    XCTAssertGreaterThanOrEqual(at[axis], node.lo[axis] - 1e-3, about)
                    XCTAssertLessThanOrEqual(at[axis], node.hi[axis] + 1e-3, about)
                }
            }
        }
        for g in 0..<4 {
            let group = try stage.node("g\(g)"), other = try fresh.node("g\(g)"), about = "step \(step), group \(g)"
            XCTAssertEqual(group.kind, .group, about)
            XCTAssertNil(group.mesh, about)
            XCTAssertTrue(group.world == other.world, about)
            XCTAssertEqual(group.hasBounds, other.hasBounds, about)
            guard group.hasBounds else { continue }
            XCTAssertEqual(group.lo, other.lo, about)
            XCTAssertEqual(group.hi, other.hi, about)
        }
    }

    func testChangedTreesMatchFreshOnes() throws {
        for seed in 1...6 {
            var dice = Dice(state: UInt64(seed)), next = 12, lift = 0, items: [Item] = []
            for id in 0..<next { items.append(Item(id: id, &dice)) }
            let live = try stage(items, lift: lift)
            for step in 0..<24 {
                let at = dice.roll(items.count)
                switch dice.roll(6) {
                case 0:
                    items.append(Item(id: next, &dice))
                    next += 1
                case 1 where items.count > 1: items.remove(at: at)
                case 2: items[at].parent = dice.roll(4)
                case 3: items[at].visible.toggle()
                case 4: lift = dice.roll(8)
                default: items[at] = Item(id: items[at].id, &dice)
                }
                try show(items, lift: lift, on: live)
                try check(items, lift: lift, on: live, against: try stage(items, lift: lift), step: step)
            }
        }
    }

    func testAnUpdatedMeshTakesTheNewBounds() {
        let entry = MeshEntry(lo: F3(-1, -2, -3), hi: F3(4, 5, 6), triangles: 7)
        XCTAssertEqual(entry.lo, F3(-1, -2, -3))
        XCTAssertEqual(entry.hi, F3(4, 5, 6))
        var data = Primitives.box()
        data.lo = F3(-7, -8, -9)
        data.hi = F3(10, 11, 12)
        entry.update(data)
        XCTAssertEqual(entry.lo, data.lo)
        XCTAssertEqual(entry.hi, data.hi)
        XCTAssertEqual(entry.triangles, data.triangles)
    }
}
