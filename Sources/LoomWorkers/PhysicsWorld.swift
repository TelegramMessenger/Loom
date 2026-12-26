@usableFromInline package enum PhysicsShapeFlags {
    @inlinable package static var alive: UInt8 { 1 }
    @inlinable package static var sensor: UInt8 { 2 }
    @inlinable package static var events: UInt8 { 4 }
    @inlinable package static var moved: UInt8 { 8 }
}

@usableFromInline package enum PhysicsContactFlags {
    @inlinable package static var touching: UInt8 { 1 }
    @inlinable package static var sensor: UInt8 { 2 }
    @inlinable package static var events: UInt8 { 4 }
}

@usableFromInline package enum PhysicsCollideResult {
    @inlinable package static var processed: UInt8 { 1 }
    @inlinable package static var disjoint: UInt8 { 2 }
    @inlinable package static var touching: UInt8 { 4 }
}

@usableFromInline package protocol PhysicsSim: IslandSim {
    var isStatic: Bool { get }
    var isKinematic: Bool { get }
    var isDynamic: Bool { get }
    var firstJoint: Int32 { get set }
}

@usableFromInline package protocol PhysicsShape {
    associatedtype Box: BoundingBox
    var body: Int32 { get }
    var category: UInt32 { get }
    var mask: UInt32 { get }
    var flags: UInt8 { get set }
    var tree: UInt8 { get }
    var fat: Box { get }
}

@usableFromInline package protocol PhysicsJoint {
    var alive: Bool { get set }
    var collideConnected: Bool { get }
    var bodyA: Int32 { get }
    var bodyB: Int32 { get }
    var nextA: Int32 { get set }
    var nextB: Int32 { get set }
}

@usableFromInline package protocol PhysicsContact {
    var shapeA: Int32 { get }
    var shapeB: Int32 { get }
    var bodyA: Int32 { get }
    var bodyB: Int32 { get }
    var flags: UInt8 { get set }
    var color: UInt8 { get set }
}

@usableFromInline package protocol PairBuffer: AnyObject {
    var pairs: [SIMD2<Int32>] { get set }
}

package final class PairScratch: PairBuffer {
    package var pairs: [SIMD2<Int32>] = []
    package init() {}
}

@inlinable @inline(__always) package func shouldShapesCollide<Shape: PhysicsShape, Sim: PhysicsSim, Joint: PhysicsJoint>(
    _ a: Int32, _ b: Int32, shapes: PhysicsBuffer<Shape>, sims: PhysicsBuffer<Sim>, joints: PhysicsBuffer<Joint>
) -> Bool {
    let ia = Int(a), ib = Int(b)
    let ba = shapes[ia].body, bb = shapes[ib].body
    if ba == bb { return false }
    if shapes[ia].category & shapes[ib].mask == 0 || shapes[ib].category & shapes[ia].mask == 0 { return false }
    let fa = shapes[ia].flags, fb = shapes[ib].flags
    if fa & PhysicsShapeFlags.sensor != 0 && fb & PhysicsShapeFlags.sensor != 0 { return false }
    let iba = Int(ba), ibb = Int(bb)
    if !sims[iba].isDynamic && !sims[ibb].isDynamic {
        guard (fa | fb) & PhysicsShapeFlags.sensor != 0, sims[iba].isKinematic || sims[ibb].isKinematic else { return false }
    }
    var jointIndex = sims[iba].firstJoint
    while jointIndex != -1 {
        let j = Int(jointIndex)
        let ja = joints[j].bodyA, jb = joints[j].bodyB
        if !joints[j].collideConnected && ((ja == ba && jb == bb) || (jb == ba && ja == bb)) {
            return false
        }
        jointIndex = ja == ba ? joints[j].nextA : joints[j].nextB
    }
    return true
}

@inlinable @inline(__always) package func updateContactPairs<Shape: PhysicsShape, Sim: PhysicsSim, Joint: PhysicsJoint, Scratch: PairBuffer>(
    moves: inout PhysicsBuffer<Int32>, shapes: PhysicsBuffer<Shape>, sims: PhysicsBuffer<Sim>, joints: PhysicsBuffer<Joint>,
    existing: PairMap, staticTree: BoxTree<Shape.Box>, dynamicTree: BoxTree<Shape.Box>,
    pool: WorkerPool, requestedWorkers: Int, maxContacts: Int, scratch: [Scratch],
    skipMovedTwins: Bool,
    create: (Int32, Int32, UInt64) -> Void
) {
    let count = moves.count
    guard count > 0 else { return }
    let workers = count >= 256 ? max(1, min(requestedWorkers, pool.maxWorkers)) : 1
    let blockSize = (count + workers - 1) / workers
    let snapshot = moves
    @inline(__always) func collect(_ lo: Int, _ hi: Int, _ output: inout [SIMD2<Int32>]) {
        output.removeAll(keepingCapacity: true)
        for m in lo..<hi {
            let s = snapshot[m]
            let isIdx = Int(s)
            guard shapes[isIdx].flags & PhysicsShapeFlags.alive != 0 else { continue }
            let box = shapes[isIdx].fat
            @inline(__always) func candidate(_ t: Int32) {
                if t == s { return }
                if skipMovedTwins {
                    let it = Int(t)
                    if shapes[it].flags & PhysicsShapeFlags.moved != 0 && t < s && shapes[it].tree == 1 { return }
                }
                if existing.find(pairKey(s, t)) != -1 { return }
                guard shouldShapesCollide(s, t, shapes: shapes, sims: sims, joints: joints) else { return }
                if output.count < maxContacts { output.append(SIMD2(s, t)) }
            }
            dynamicTree.visit(box) { candidate($0) }
            if shapes[isIdx].tree != 0 && !sims[Int(shapes[isIdx].body)].isStatic {
                staticTree.visit(box) { candidate($0) }
            }
        }
    }
    pool.distribute(count, threshold: 256, requested: requestedWorkers, block: blockSize) { _, lo, hi in
        collect(lo, hi, &scratch[lo / blockSize].pairs)
    }
    for m in 0..<count { shapes[Int(snapshot[m])].flags &= ~PhysicsShapeFlags.moved }
    for b in 0..<workers {
        for pair in scratch[b].pairs { create(pair.x, pair.y, pairKey(pair.x, pair.y)) }
    }
    moves.removeAll()
}

@inlinable @inline(__always) package func removeContactPair<Contact: PhysicsContact>(
    at index: Int, contacts: inout PhysicsBuffer<Contact>, pairs: inout PairMap
) {
    pairs.remove(pairKey(contacts[index].shapeA, contacts[index].shapeB))
    let last = contacts.count - 1
    if index != last {
        pairs.update(pairKey(contacts[last].shapeA, contacts[last].shapeB), Int32(index))
    }
    contacts.swapRemove(index)
}

@inlinable @inline(__always) package func finishCollidePass<Contact: PhysicsContact, State: IslandState>(
    count: Int, results: PhysicsBuffer<UInt8>, contacts: PhysicsBuffer<Contact>, states: PhysicsBuffer<State>, clearMask: UInt8,
    destroy: (Int) -> Void, wake: (Int32) -> Void, onTransition: (Int, Bool) -> Void
) {
    var i = count - 1
    while i >= 0 {
        defer { i -= 1 }
        let result = results[i]
        guard result & PhysicsCollideResult.processed != 0 else { continue }
        if result & PhysicsCollideResult.disjoint != 0 {
            destroy(i)
            continue
        }
        let bodyA = contacts[i].bodyA, bodyB = contacts[i].bodyB
        let flags = contacts[i].flags
        let fa = states[Int(bodyA)].flags, fb = states[Int(bodyB)].flags
        let wasTouching = flags & PhysicsContactFlags.touching != 0
        let touching = result & PhysicsCollideResult.touching != 0
        if touching {
            contacts[i].flags |= PhysicsContactFlags.touching
        } else {
            contacts[i].flags &= ~clearMask
        }
        if touching != wasTouching {
            if touching {
                if fa & BodyFlags.awake == 0 { wake(bodyA) }
                if fb & BodyFlags.awake == 0 { wake(bodyB) }
            }
            if flags & PhysicsContactFlags.events != 0 { onTransition(i, touching) }
        }
    }
}

@inlinable @inline(__always) package func unlinkBodyJoint<Sim: PhysicsSim, Joint: PhysicsJoint>(
    _ joint: Int32, from body: Int32, sims: PhysicsBuffer<Sim>, joints: PhysicsBuffer<Joint>
) {
    var prev: Int32 = -1
    var cur = sims[Int(body)].firstJoint
    while cur != -1 {
        let next = joints[Int(cur)].bodyA == body ? joints[Int(cur)].nextA : joints[Int(cur)].nextB
        if cur == joint {
            if prev == -1 {
                sims[Int(body)].firstJoint = next
            } else if joints[Int(prev)].bodyA == body {
                joints[Int(prev)].nextA = next
            } else {
                joints[Int(prev)].nextB = next
            }
            return
        }
        prev = cur
        cur = next
    }
}

@inlinable @inline(__always) package func wakeWorldBody<State: IslandState, Sim: PhysicsSim>(
    _ body: Int32, states: PhysicsBuffer<State>, sims: PhysicsBuffer<Sim>, awakeBodyCount: inout Int
) {
    guard !sims[Int(body)].isStatic else { return }
    if states[Int(body)].flags & BodyFlags.awake == 0 {
        states[Int(body)].flags |= BodyFlags.awake
        awakeBodyCount += 1
    }
    sims[Int(body)].sleepTime = 0
}

@inlinable @inline(__always) package func sleepWorldBody<State: IslandState, Sim: PhysicsSim>(
    _ body: Int32, states: PhysicsBuffer<State>, sims: PhysicsBuffer<Sim>, awakeBodyCount: inout Int
) -> Bool {
    guard !sims[Int(body)].isStatic else { return false }
    if states[Int(body)].flags & BodyFlags.awake != 0 { awakeBodyCount = max(0, awakeBodyCount - 1) }
    states[Int(body)].stop()
    return true
}

@inlinable @inline(__always) package func destroyBodyJoints<Sim: PhysicsSim, Joint: PhysicsJoint>(
    of body: Int32, sims: PhysicsBuffer<Sim>, joints: PhysicsBuffer<Joint>, destroy: (Int32) -> Void
) {
    var joint = sims[Int(body)].firstJoint
    while joint != -1 {
        let j = Int(joint)
        let next = joints[j].bodyA == body ? joints[j].nextA : joints[j].nextB
        destroy(joint)
        joint = next
    }
}

@inlinable @inline(__always) package func destroyBodyContacts<Contact: PhysicsContact>(
    of body: Int32, contacts: PhysicsBuffer<Contact>, wake: (Int32) -> Void, destroy: (Int) -> Void
) {
    var i = contacts.count - 1
    while i >= 0 {
        let bodyA = contacts[i].bodyA, bodyB = contacts[i].bodyB
        if bodyA == body || bodyB == body {
            if contacts[i].flags & PhysicsContactFlags.touching != 0 { wake(bodyA == body ? bodyB : bodyA) }
            destroy(i)
        }
        i -= 1
    }
}

@inlinable @inline(__always) package func markShapeMoved<Shape: PhysicsShape>(
    _ shape: Int32, shapes: PhysicsBuffer<Shape>, moves: inout PhysicsBuffer<Int32>
) {
    if shapes[Int(shape)].flags & PhysicsShapeFlags.moved == 0 {
        shapes[Int(shape)].flags |= PhysicsShapeFlags.moved
        moves.append(shape)
    }
}
