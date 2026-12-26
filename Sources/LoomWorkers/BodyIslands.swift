@usableFromInline package struct BodyIslands {
    @usableFromInline var parents: ContiguousArray<Int32> = []
    @usableFromInline var least: ContiguousArray<Float> = []

    @inlinable package init() {}

    @inlinable package var bytes: Int { (parents.capacity + least.capacity) * 4 }

    @inlinable package subscript(_ body: Int32) -> Int32 {
        @inline(__always) get { parents[Int(body)] }
        @inline(__always) set { parents[Int(body)] = newValue }
    }

    @inlinable mutating func resize(_ bodies: Int) {
        guard parents.count < bodies else { return }
        parents.append(contentsOf: repeatElement(-1, count: bodies - parents.count))
        least.append(contentsOf: repeatElement(.infinity, count: bodies - least.count))
    }

    @inlinable @inline(__always) package mutating func root(of body: Int32) -> Int32 {
        var root = self[body]
        if root == body { return body }
        while self[root] != root { root = self[root] }
        var i = body
        while self[i] != root {
            let next = self[i]
            self[i] = root
            i = next
        }
        return root
    }

    @inlinable @inline(__always) package mutating func join(_ a: Int32, _ b: Int32) {
        let first = root(of: a), second = root(of: b)
        if first != second { self[max(first, second)] = min(first, second) }
    }

    @inlinable package mutating func join<State: IslandState, Sim: IslandSim>(
        _ bodies: PhysicsBuffer<Int32>, _ states: PhysicsBuffer<State>, _ sims: PhysicsBuffer<Sim>, contacts: PhysicsBuffer<Int32>, joints: PhysicsBuffer<Int32>, wakingAllowed: Bool,
        contact: (Int32) -> (Int32, Int32), joint: (Int32) -> (Int32, Int32)
    ) -> Bool {
        resize(states.count)
        for k in 0..<bodies.count {
            let i = Int(bodies[k])
            parents[i] = states[i].flags & BodyFlags.dynamic != 0 ? Int32(i) : -1
            least[i] = .infinity
        }
        @inline(__always) func connect(_ pair: (Int32, Int32)) -> Bool {
            let a = Int(pair.0), b = Int(pair.1)
            let fa = states[a].flags, fb = states[b].flags
            if fa & fb & BodyFlags.dynamic != 0 {
                if !wakingAllowed && fa & fb & BodyFlags.awake == 0 { return false }
                join(pair.0, pair.1)
            } else if fa & BodyFlags.kinematic != 0 && fb & BodyFlags.dynamic != 0 {
                if states[a].isMoving { sims[b].sleepTime = 0 }
            } else if fb & BodyFlags.kinematic != 0 && fa & BodyFlags.dynamic != 0 {
                if states[b].isMoving { sims[a].sleepTime = 0 }
            }
            return true
        }
        for k in 0..<contacts.count { guard connect(contact(contacts[k])) else { return false } }
        for k in 0..<joints.count { guard connect(joint(joints[k])) else { return false } }
        for k in 0..<bodies.count {
            let i = bodies[k]
            guard self[i] >= 0, states[Int(i)].flags & BodyFlags.awake != 0 else { continue }
            let root = Int(root(of: i))
            least[root] = min(least[root], sims[Int(i)].sleepTime)
        }
        return true
    }

    @inlinable package mutating func sleep<State: IslandState, Sim: IslandSim>(
        _ bodies: PhysicsBuffer<Int32>, _ states: PhysicsBuffer<State>, _ sims: PhysicsBuffer<Sim>, after timeToSleep: Float, platform: (Int32) -> Void
    ) -> Int {
        var awakeCount = 0
        for k in 0..<bodies.count {
            let i = Int(bodies[k]), flags = states[i].flags
            if flags & BodyFlags.kinematic != 0 {
                if flags & BodyFlags.awake != 0 {
                    if sims[i].sleepTime >= timeToSleep { platform(Int32(i)) } else { awakeCount += 1 }
                }
                continue
            }
            guard parents[i] >= 0 else { continue }
            let time = least[Int(root(of: Int32(i)))]
            guard time < .infinity else { continue }
            if time >= timeToSleep {
                states[i].stop()
            } else {
                if flags & BodyFlags.awake == 0 {
                    states[i].flags |= BodyFlags.awake
                    sims[i].sleepTime = 0
                }
                awakeCount += 1
            }
        }
        return awakeCount
    }

    @inlinable @inline(__always) package mutating func sleepWorld<State: IslandState, Sim: IslandSim, Contact: PhysicsContact, Joint: PhysicsJoint>(
        awake: inout PhysicsBuffer<Int32>, states: PhysicsBuffer<State>, sims: PhysicsBuffer<Sim>,
        contacts: PhysicsBuffer<Contact>, solvedContacts: inout PhysicsBuffer<Int32>, contactMask: UInt8,
        joints: PhysicsBuffer<Joint>, activeJoints: inout PhysicsBuffer<Int32>,
        after timeToSleep: Float,
        platform: (Int32) -> Void,
        joint: (Int32) -> (Int32, Int32)
    ) -> Int {
        var local = BodyIslands()
        swap(&local, &self)
        defer { swap(&local, &self) }
        if !local.join(awake, states, sims, contacts: solvedContacts, joints: activeJoints, wakingAllowed: false, contact: { (contacts[Int($0)].bodyA, contacts[Int($0)].bodyB) }, joint: joint) {
            awake.list(sims.count) { states[$0].flags & BodyFlags.alive != 0 }
            solvedContacts.list(contacts.count) { contacts[$0].flags & contactMask == PhysicsContactFlags.touching }
            activeJoints.list(joints.count) { joints[$0].alive }
            _ = local.join(awake, states, sims, contacts: solvedContacts, joints: activeJoints, wakingAllowed: true, contact: { (contacts[Int($0)].bodyA, contacts[Int($0)].bodyB) }, joint: joint)
        }
        return local.sleep(awake, states, sims, after: timeToSleep, platform: platform)
    }
}

@usableFromInline package enum BodyFlags {
    @inlinable package static var alive: UInt32 { 1 }
    @inlinable package static var awake: UInt32 { 2 }
    @inlinable package static var bullet: UInt32 { 4 }
    @inlinable package static var fixedRotation: UInt32 { 8 }
    @inlinable package static var sleepEnabled: UInt32 { 32 }
    @inlinable package static var dynamic: UInt32 { 64 }
    @inlinable package static var kinematic: UInt32 { 128 }
}

@usableFromInline package protocol IslandState {
    var flags: UInt32 { get set }
    var isMoving: Bool { get }
    mutating func stop()
}

@usableFromInline package protocol IslandSim {
    var sleepTime: Float { get set }
}

extension PhysicsBuffer where T == Int32 {
    @inlinable package mutating func list(_ count: Int, where holds: (Int) -> Bool) {
        removeAll()
        for i in 0..<count where holds(i) { append(Int32(i)) }
    }

    @inlinable @inline(__always) package mutating func popSlot() -> Int32? {
        guard count > 0 else { return nil }
        let id = self[count - 1]
        removeLast()
        return id
    }
}
