import LoomSIMD

extension LoomPhysicsSimulation {
    @discardableResult
    func endGlide(_ i: Int) -> Bool {
        guard bodies[i].drive != nil else { return false }
        bodies[i].drive = nil
        driveCount -= 1
        return true
    }

    @discardableResult
    func endSteering(_ i: Int) -> Bool {
        guard bodies[i].steering != nil else { return false }
        bodies[i].steering = nil
        bodies[i].walking = false
        steerCount -= 1
        return true
    }

    func stepDrives() {
        for i in bodies.indices {
            guard var drive = bodies[i].drive else { continue }
            drive.steps -= 1
            if drive.steps > 0 {
                bodies[i].drive = drive
            } else {
                let body = bodies[i].id
                world.setLinearVelocity(body, .zero)
                if world.position(body) != drive.destination {
                    world.setTransform(body, position: drive.destination, angle: world.angle(body))
                }
                endGlide(i)
                if handlers.contains("arrive") { arrivals.append(bodies[i].element.style.id) }
            }
        }
    }

    func stepSteering(_ h: Float) {
        let arrival = 1.5 / config.scale
        for i in bodies.indices {
            guard let steer = bodies[i].steering else { continue }
            let b = bodies[i].id
            let p = world.position(b)
            let v = world.linearVelocity(b)
            let horizontal = steer.target.y.isNaN
            let target = V2(steer.target.x, horizontal ? p.y : steer.target.y)
            let delta = target - p
            let distance = length(delta)
            if distance <= arrival {
                world.setLinearVelocity(b, V2(0, horizontal ? v.y : 0))
                endSteering(i)
                if handlers.contains("arrive") { arrivals.append(bodies[i].element.style.id) }
                continue
            }
            let braking = max(steer.speed * steer.speed / (2 * steer.acceleration), arrival)
            let wanted = delta / distance * min(steer.speed, steer.speed * distance / braking)
            var change = wanted - (horizontal ? V2(v.x, wanted.y) : v)
            let most = steer.acceleration * h
            let size = length(change)
            if size > most { change = change / size * most }
            let next = horizontal ? V2(v.x + change.x, v.y) : v + change
            world.setLinearVelocity(b, next)
            world.wake(b)
            if abs(next.x) * config.scale > 4 { bodies[i].facing = next.x < 0 ? -1 : 1 }
            bodies[i].walking = true
        }
    }
}
