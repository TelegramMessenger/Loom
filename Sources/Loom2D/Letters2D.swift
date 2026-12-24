import Foundation
import LoomCore
import LoomUI

extension LoomPhysicsPlugin {
    public var activeLetterSets: Int { letterSets.count }

    public var letterBodies: Int { letterSets.reduce(0) { $0 + $1.ids.count } }

    func letterSet(_ id: String) -> Int? {
        if let k = letterSets.firstIndex(where: { $0.element.style.id == id }) { return k }
        guard let view, let host = letterHosts.values.first(where: { $0.element.style.id == id }) else { return nil }
        let e = host.element
        guard case let .record(r) = e.style.body, let letters = view.beginLetters(e) else { return nil }
        guard P2Letters.canBegin(currentBodies: bodies.count + letterBodies, letterCount: letters.count, maxBodies: config.maxBodies) else {
            letters.end()
            return nil
        }
        let s = config.scale
        let spec = P2Letters.Config(r)
        let sd = spec.shapeDef
        var bd = spec.bodyDef
        var ids: [Int32] = []
        var rest: [CGPoint] = []
        ids.reserveCapacity(letters.count)
        rest.reserveCapacity(letters.count)
        for f in letters.frames {
            let c = P2Letters.restCenter(for: f, origin: host.origin)
            let p = V2(Float(c.x), Float(c.y)) / s
            bd.position = p
            let id = world.createBody(bd)
            world.addShape(id, P2Letters.boxGeometry(for: f, scale: s), sd)
            ids.append(id)
            rest.append(c)
        }
        letterSets.append(LetterSet(element: e, letters: letters, ids: ids, joints: [Int32](repeating: -1, count: ids.count), rest: rest, origin: host.origin, started: clock, spring: spec.spring))
        return letterSets.count - 1
    }

    func syncLetters() {
        var k = letterSets.count - 1
        while k >= 0 {
            let set = letterSets[k]
            if !set.letters.isActive || letterHosts[ObjectIdentifier(set.element)]?.origin != set.origin { endLetters(at: k) }
            k -= 1
        }
    }

    func stepLetters(alpha: Float) -> Int {
        let s = CGFloat(config.scale)
        var awake = 0
        var k = letterSets.count - 1
        while k >= 0 {
            defer { k -= 1 }
            guard letterSets[k].letters.isActive else {
                endLetters(at: k)
                continue
            }
            if let from = letterSets[k].snap {
                switch P2Letters.snapStep(started: letterSets[k].snapStart, clock: clock) {
                case .finished:
                    endLetters(at: k)
                    continue
                case let .active(left):
                    let letters = letterSets[k].letters
                    for (i, f) in from.enumerated() {
                        let pose = P2Letters.snapPose(f, left: left)
                        letters.setTransform(i, LoomPhysicsPlugin.letterTransform(pose.dx, pose.dy, cos: cos(pose.angle), sin: sin(pose.angle)))
                    }
                    awake += from.count
                    continue
                }
            }
            let age = clock - letterSets[k].started
            for (i, id) in letterSets[k].ids.enumerated() where letterSets[k].joints[i] < 0 {
                let y = CGFloat(world.position(id).y) * s
                if P2Letters.shouldCatch(velocityY: world.linearVelocity(id).y, y: y, restY: letterSets[k].rest[i].y, age: age, catchAfter: letterSets[k].spring.catchAfter) {
                    letterSets[k].joints[i] = catchLetter(id, rest: letterSets[k].rest[i], letterSets[k].spring)
                }
            }
            let set = letterSets[k]
            var motion = P2Letters.Motion()
            for (i, id) in set.ids.enumerated() {
                let xf = world.interpolatedTransform(id, alpha: alpha)
                let dx = CGFloat(xf.p.x) * s - set.rest[i].x
                let dy = CGFloat(xf.p.y) * s - set.rest[i].y
                set.letters.setTransform(i, LoomPhysicsPlugin.letterTransform(dx, dy, cos: CGFloat(xf.q.x), sin: CGFloat(xf.q.y)))
                motion.record(caught: set.joints[i] >= 0, dx: dx, dy: dy, cos: xf.q.x, sin: xf.q.y,
                              velocity: world.linearVelocity(id), angularVelocity: world.angularVelocity(id))
            }
            awake += set.ids.count
            if motion.shouldBeginSnap(age: age, scale: config.scale) { beginSnap(k) }
        }
        return awake
    }

    func catchLetter(_ id: Int32, rest: CGPoint, _ spring: P2Letters.Spring) -> Int32 {
        world.createJoint(P2Letters.catchJoint(body: id, ground: world.groundBody, rest: rest, scale: config.scale, gravity: world.gravity, spring: spring))
    }

    func beginSnap(_ k: Int) {
        let s = CGFloat(config.scale)
        var from: [P2Letters.Pose] = []
        from.reserveCapacity(letterSets[k].ids.count)
        for (i, id) in letterSets[k].ids.enumerated() {
            let p = world.position(id)
            from.append(P2Letters.Pose(dx: CGFloat(p.x) * s - letterSets[k].rest[i].x,
                                       dy: CGFloat(p.y) * s - letterSets[k].rest[i].y,
                                       angle: CGFloat(world.angle(id))))
            world.destroyBody(id)
        }
        letterSets[k].ids = []
        letterSets[k].snap = from
        letterSets[k].snapStart = clock
    }

    static func letterTransform(_ dx: CGFloat, _ dy: CGFloat, cos: CGFloat, sin: CGFloat) -> LoomTransform3D {
        LoomTransform3D(affine: LoomTransform(a: cos, b: sin, c: -sin, d: cos, tx: dx, ty: dy))
    }

    func endLetters(at k: Int) {
        let set = letterSets.remove(at: k)
        for id in set.ids { world.destroyBody(id) }
        set.letters.end()
    }

    func endAllLetters() {
        while !letterSets.isEmpty { endLetters(at: letterSets.count - 1) }
    }
}
