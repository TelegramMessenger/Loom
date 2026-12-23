import LoomCore
import LoomSIMD

extension LoomPhysicsPlugin {
    func wakeDeformables() {
        for model in deformables where model.body.sleeping {
            queueDeformableWake(model)
            model.body.wake()
        }
    }

    func queueDeformableWake(_ model: P2Deformable) {
        guard handlers.contains("physicsWake"), pendingPhysicsNotes.count < Self.maxEventsPerFrame else { return }
        pendingPhysicsNotes.append(("physicsWake", [.string(model.element?.style.id ?? "")]))
    }

    func performDeformable(_ name: String, _ args: [Value]) -> Bool {
        guard !deformables.isEmpty, let id = args.first?.asString,
              let model = deformables.first(where: { $0.element?.style.id == id }),
              ["p2d.push", "p2d.velocity", "p2d.place"].contains(name), args.count >= 3 else { return false }
        let p = SIMD3(clamp(args[1], 0, -100_000...100_000), clamp(args[2], 0, -100_000...100_000), 0)
        if model.body.sleeping { queueDeformableWake(model) }
        if name == "p2d.place" {
            model.body.move(by: p - model.body.center)
        } else {
            model.body.kick(p, replacing: name == "p2d.velocity")
        }
        model.dirty = true
        return true
    }

    func queryDeformable(_ name: String, _ args: [Value]) -> Value? {
        func number(_ i: Int) -> Float? {
            guard let v = args.finiteFloat(at: i), abs(v) <= 100_000 else { return nil }
            return v
        }
        switch name {
        case "p2d.body":
            guard let id = args.first?.asString, let model = deformables.first(where: { $0.element?.style.id == id }) else { return nil }
            let p = model.body.center
            return .record(["x": .double(Double(p.x)), "y": .double(Double(p.y)), "measure": .double(Double(model.body.measure)),
                            "restMeasure": .double(Double(model.body.restMeasure)), "sleeping": .bool(model.body.sleeping)])
        case "p2d.pointQuery":
            guard !deformables.isEmpty, let x = number(0), let y = number(1),
                  let id = hitDeformable(SIMD3(x, y, 0))?.element?.style.id else { return nil }
            return .string(id)
        default:
            return nil
        }
    }
}
