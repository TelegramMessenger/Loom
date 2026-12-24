import Foundation
import LoomCore
import LoomSIMD

extension LoomPhysicsSimulation {
    public var holdsPointer: Bool { worlds.contains { $0.pressed != nil } }

    public func pointerDown(at p: CGPoint) -> Bool {
        pressedWorld = nil
        guard !followers.isEmpty else { return press(at: p) }
        for w in orderedWorlds.reversed() where w.pressPoint(p) != nil {
            if w.press(at: p) {
                pressedWorld = w
                return true
            }
        }
        return false
    }

    public func pointerDragged(to p: CGPoint) -> Bool { (pressedWorld ?? self).drag(to: p) }

    public func pointerUp(at p: CGPoint) -> Bool {
        let w = pressedWorld ?? self
        pressedWorld = nil
        return w.release(at: p)
    }

    public func pointerCancelled() {
        let w = pressedWorld ?? self
        pressedWorld = nil
        w.cancelPress()
    }

    private func cancelPress() {
        guard pressed != nil else { return }
        pressed = nil
        dragSamples = nil
        pointerActions &+= 1
        releaseExtra()
        endMouseJoint()
    }

    private func endMouseJoint() {
        guard mouseJoint >= 0 else { return }
        world.destroyJoint(mouseJoint)
        mouseJoint = -1
        startIfNeeded()
    }

    private func press(at p: CGPoint) -> Bool {
        guard let q = pressPoint(p), let host else { return false }
        pointerWillPress()
        let wp = V2(Float(q.x), Float(q.y)) / config.scale
        pointerActions &+= 1
        let time = pointerTime()
        dragSamples = (q, time, q, time)
        if grabsExtra(at: q) { return true }
        if let id = world.queryPoint(wp), let i = byBody[id] {
            let b = bodies[i]
            if b.drag && world.bodyType(id) == .dynamic {
                var jd = P2JointDef(type: .mouse, bodyA: -1, bodyB: id)
                jd.target = wp
                jd.localAnchorB = world.transform(id).invApply(wp)
                jd.hertz = 6
                jd.dampingRatio = 0.7
                jd.maxForce = 1000 * world.mass(id) * max(10, length(world.gravity))
                mouseJoint = world.createJoint(jd)
                pressed = (b.element, q, false)
                startIfNeeded()
                return true
            }
            if b.element.style.onTap == nil, handlers.contains("drag") || handlers.contains("drop") {
                pressed = (b.element, q, false)
                return true
            }
        }
        if let c = container, handlers.contains("drag") || handlers.contains("drop"), host.interactiveElement(at: p) == nil {
            pressed = (c, q, false)
            if handlers.contains("tap") { host.handlePhysics("tap", [.double(Double(q.x)), .double(Double(q.y))]) }
            return true
        }
        if handlers.contains("tap"), host.interactiveElement(at: p) == nil {
            host.handlePhysics("tap", [.double(Double(q.x)), .double(Double(q.y))])
            return true
        }
        return false
    }

    private func drag(to p: CGPoint) -> Bool {
        guard let press = pressed else { return false }
        guard let host, let c = container, let raw = host.physicsPoint(p, in: c) else { return true }
        let q = contentPoint(raw)
        if hypot(q.x - press.start.x, q.y - press.start.y) > 4 { pressed?.moved = true }
        pointerActions &+= 1
        if let s = dragSamples { dragSamples = (s.2, s.3, q, pointerTime()) }
        dragExtra(to: q)
        if mouseJoint >= 0 {
            world.setJointTarget(mouseJoint, V2(Float(q.x), Float(q.y)) / config.scale)
            startIfNeeded()
        }
        if handlers.contains("drag"), pressed?.moved == true {
            host.handlePhysics("drag", [.string(press.element === c ? "" : press.element.style.id), .double(Double(q.x)), .double(Double(q.y))])
        }
        return true
    }

    private func release(at p: CGPoint) -> Bool {
        guard let press = pressed, let host else { return false }
        pressed = nil
        pointerActions &+= 1
        releaseExtra()
        if handlers.contains("drop"), press.moved, let c = container, let raw = host.physicsPoint(p, in: c) {
            let q = contentPoint(raw)
            var v = CGPoint.zero
            if let i = index[ObjectIdentifier(press.element)] {
                let bv = world.linearVelocity(bodies[i].id) * config.scale
                v = CGPoint(x: CGFloat(bv.x), y: CGFloat(bv.y))
            } else if let s = dragSamples, s.3 - s.1 > 0.001 {
                v = CGPoint(x: (s.2.x - s.0.x) / CGFloat(s.3 - s.1), y: (s.2.y - s.0.y) / CGFloat(s.3 - s.1))
            }
            host.handlePhysics("drop", [.string(press.element === c ? "" : press.element.style.id), .double(Double(q.x)), .double(Double(q.y)), .double(Double(v.x.rounded())), .double(Double(v.y.rounded()))])
        }
        dragSamples = nil
        if !press.moved, mouseJoint < 0, press.element !== container, press.element.style.onTap == nil, handlers.contains("tap"), index[ObjectIdentifier(press.element)].map({ !bodies[$0].drag }) ?? true {
            host.handlePhysics("tap", [.double(Double(press.start.x)), .double(Double(press.start.y))])
        }
        endMouseJoint()
        if !press.moved, press.element !== container, let action = press.element.style.onTap {
            host.runtime.perform(action: action, on: press.element)
            host.updateNow()
        }
        return true
    }
}
