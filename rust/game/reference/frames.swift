import Foundation

struct Random {
    var state: UInt64
    mutating func below(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(limit))
    }
    mutating func between(_ low: Float, _ high: Float) -> Float { low + (high - low) * (Float(below(1_000_000)) / 1_000_000) }
    mutating func value(_ low: Float, _ high: Float, _ odds: Int) -> Float {
        below(odds) == 0 ? floats[below(floats.count)] : between(low, high)
    }
    mutating func point(_ low: Float, _ high: Float, _ odds: Int) -> SIMD3<Float> {
        let x = value(low, high, odds), y = value(low, high, odds)
        return SIMD3(x, y, value(low, high, odds))
    }
    mutating func pair(_ low: Float, _ high: Float, _ odds: Int) -> SIMD2<Float> {
        let x = value(low, high, odds)
        return SIMD2(x, value(low, high, odds))
    }
    mutating func seconds(_ odds: Int) -> Double {
        below(odds) == 0 ? doubles[below(doubles.count)] : 1 / Double([24, 30, 50, 60, 75, 90, 120, 144, 165, 240][below(10)])
    }
    mutating func integer() -> Int { below(10) < 6 ? below(221) - 20 : integers[below(integers.count)] }
}

let floats: [Float] = [.nan, .infinity, -.infinity, 1e30, -1e30, 1e-30, 1e7, 0, -0.0, .greatestFiniteMagnitude]
let doubles: [Double] = [.nan, .infinity, -.infinity, 0, -0.0, -1, 1e-300, 1e-9, 0.1, 1, 10, 1e9, 1e18, 9.3e18, 1e300, .greatestFiniteMagnitude]
let integers = [0, -1, 1, 999, 1000, 1001, Int(Int32.max), Int(Int32.min), .max, .min, .max / 2]

struct Hash {
    var value: UInt64 = 0xCBF2_9CE4_8422_2325
    var nans = 0
    mutating func add(_ word: UInt64) { value = (value ^ word) &* 0x100_0000_01B3 }
    mutating func add(_ number: Int) { add(UInt64(bitPattern: Int64(number))) }
    mutating func add(_ flag: Bool) { add(flag ? 1 : 0 as UInt64) }
    mutating func add(_ text: String) { for byte in text.utf8 { add(UInt64(byte)) } }
    mutating func add(_ number: Float) {
        if number.isNaN { nans += 1 }
        add(number.isNaN ? 1 : UInt64(number.bitPattern))
    }
    mutating func add(_ number: Double) {
        if number.isNaN { nans += 1 }
        add(number.isNaN ? 1 : number.bitPattern)
    }
    mutating func add(_ point: SIMD3<Float>) { for axis in 0..<3 { add(point[axis]) } }
    mutating func add(_ point: SIMD2<Float>) { for axis in 0..<2 { add(point[axis]) } }
}

#if canImport(Darwin)
let applesOwn = true
#else
let applesOwn = false
#endif

func unsure(_ rig: LoomCameraRig, _ target: SIMD3<Float>) -> Bool {
    guard !applesOwn, let low = rig.boundsMin, let high = rig.boundsMax else { return false }
    let ends = [low + rig.viewHalf, high - rig.viewHalf, rig.anchor + rig.lead, rig.position, rig.previous, target]
    return ends.contains { $0.x.isNaN || $0.y.isNaN || $0.z.isNaN }
}

func camera(_ random: inout Random) {
    var rig = LoomCameraRig(), hash = Hash(), settled = 0, shaken = 0, place = SIMD3<Float>(0, 0, 0)
    let odds = random.below(3) == 0 ? 40 : 1 << 40
    if random.below(4) > 0 { rig.smoothing = random.value(-0.02, 0.5, odds) }
    if random.below(2) == 0 { rig.deadZone = random.point(-1, 60, odds) }
    if random.below(2) == 0 { rig.lookAhead = random.point(-0.2, 0.8, odds) }
    if random.below(2) == 0 { rig.lookAheadSmoothing = random.value(-0.05, 0.6, odds) }
    if random.below(2) == 0 {
        let low = random.point(-300, 0, odds)
        rig.boundsMin = low
        rig.boundsMax = low + random.point(0, 500, odds)
    }
    if random.below(3) == 0 { rig.viewHalf = random.point(0, 150, odds) }
    if random.below(3) == 0 { rig.shakeAmplitude = random.point(0, 20, odds) }
    if random.below(4) == 0 { rig.shakeFrequency = random.value(0, 40, odds) }
    if random.below(4) == 0 { rig.shakeDecay = random.value(0, 4, odds) }
    if random.below(2) == 0 { rig.seed(random.state) }
    for frame in 0..<160 {
        let action = random.below(60)
        if action < 8 { place = random.point(-400, 400, odds) } else if action < 40 { place += random.point(-4, 4, odds) }
        let velocity = random.below(3) == 0 ? random.point(-200, 200, odds) : SIMD3<Float>(0, 0, 0)
        let dt = random.below(30) == 0 ? floats[random.below(floats.count)] : 1 / Float([30, 60, 120][random.below(3)])
        let amount = random.value(-0.2, 1, odds), half = random.point(0, 200, odds), alpha = random.value(-0.2, 1.2, odds)
        if action == 41 { rig.shake(amount) }
        if action == 42 { rig.fit(viewHalf: half) }
        if action == 43 { rig.reset(to: place) }
        if action == 44 { rig.aim(at: place) }
        if action == 45 { rig.stepShake(dt) } else { rig.step(target: place, velocity: velocity, dt: dt) }
        if unsure(rig, place) {
            print("camera unsure \(frame / 40)")
            return
        }
        for point in [rig.position, rig.previous, rig.shakeOffset, rig.previousShake, rig.anchor, rig.lead, rig.goal, rig.interpolated(alpha), rig.clamp(place)] { hash.add(applesOwn ? point : point + SIMD3(0, 0, 0)) }
        hash.add(rig.trauma)
        hash.add(rig.settled)
        hash.add(rig.started)
        settled += rig.settled ? 1 : 0
        shaken += rig.trauma > 0 ? 1 : 0
        if frame % 40 == 39 { print("camera \(settled) \(shaken) \(hash.nans) \(hash.value)") }
    }
}

func clock(_ random: inout Random) {
    var clock = LoomFixedClock(hz: random.integer(), maxSteps: random.below(3) == 0 ? random.integer() : 1 + random.below(8)), hash = Hash()
    let rate = random.seconds(20)
    for _ in 0..<160 {
        switch random.below(120) {
        case 0: clock.setHz(random.integer())
        case 1: clock.setTimeScale(random.seconds(3) * 100)
        case 2: clock.maxSteps = random.integer()
        case 3: clock.reset()
        case 4: clock.paused.toggle()
        default: break
        }
        hash.add(clock.advance(random.below(9) == 0 ? random.seconds(3) : rate))
        for number in [clock.hz, clock.maxSteps, Int(clock.pending), Int(clock.steps), Int(clock.dropped)] { hash.add(number) }
        for number in [clock.dt, clock.time, clock.timeScale, Double(clock.alpha)] { hash.add(number) }
    }
    hash.add(LoomFixedClock.ticksEvery(hz: random.integer(), tickHz: random.seconds(2)))
    print("clock \(clock.steps) \(clock.dropped) \(hash.nans) \(hash.value)")
}

func sprites(_ random: inout Random) {
    var hash = Hash(), changes = 0, events = 0, ends = 0
    let names = ["idle", "run", "caf\u{E9}", "cafe\u{301}", "land"]
    let clips = (0..<random.below(5)).map { _ -> LoomSpriteClip in
        let name = names[random.below(5)], frames = (0..<random.below(7)).map { _ in Int32(random.below(40)) - 2 }
        let fps = random.value(0, 60, 12)
        let count = random.below(3) > 0 ? 0 : random.below(8) == 0 ? random.below(7) : max(1, frames.count)
        let holds = (0..<count).map { _ in random.below(60) == 0 ? doubles[random.below(doubles.count)] : Double(1 + random.below(40)) / 100 }
        let loop = random.below(3) > 0, next = random.below(2) == 0 ? names[random.below(5)] : nil
        let events = (0..<random.below(4)).map { _ in LoomSpriteEvent(frame: Int32(random.below(8)) - 1, name: names[random.below(5)]) }
        return LoomSpriteClip(name: name, frames: frames, fps: fps, holds: holds, loop: loop, next: next, events: events)
    }
    let width = random.integer(), height = random.integer(), columns = random.integer(), margin = random.integer()
    var sheet = LoomSpriteSheet(image: "", frameWidth: width, frameHeight: height, columns: columns, margin: margin, spacing: random.integer(), clips: clips)
    var animator = LoomSpriteAnimator(clip: random.below(6) - 1)
    let rate = random.seconds(20)
    for _ in 0..<160 {
        let action = random.below(200), number = random.below(7) - 1
        if action == 0 { animator.play(number, restart: random.below(2) == 0) }
        if action == 1 || action == 2 { animator.seek(random.below(3) == 0 ? random.seconds(2) : Double(random.below(4000)) / 1000, sheet: sheet) }
        if action == 3 { animator.speed = random.value(-0.5, 4, 5) }
        if action == 4 { animator.start(sheet) { hash.add($0); hash.add($1) } }
        if action == 5, let clip = sheet.clips.indices.last { sheet.clips[clip].fps = random.value(-1, 60, 4) }
        if action == 6, let clip = sheet.clips.indices.last { sheet.clips[clip].holds = [0.1, 0.25] }
        let changed = animator.advance(random.below(20) == 0 ? random.seconds(2) : rate, sheet: sheet, event: { events += 1; hash.add($0); hash.add($1) }, ended: { ends += 1; hash.add($0) })
        changes += changed ? 1 : 0
        hash.add(changed)
        hash.add(animator.finished)
        for number in [animator.clip, animator.index, Int(animator.frame(in: sheet))] { hash.add(number) }
        hash.add(animator.time)
    }
    let frame = sheet.sourceRect(frame: Int32(truncatingIfNeeded: random.integer()))
    for side in [frame.x, frame.y, frame.width, frame.height] { hash.add(side) }
    print("sprites \(changes) \(events) \(ends) \(hash.nans) \(hash.value)")
}

func write(_ bytes: [UInt8]?) -> String {
    guard let bytes else { return "none" }
    var hash = Hash()
    for byte in bytes { hash.add(UInt64(byte)) }
    return "\(bytes.count) \(hash.value)"
}

func pixels(_ random: inout Random) {
    let characters: [Character] = ["a", "b", ".", " ", "K", "\n", "#", "\u{e9}", "e\u{301}", "\r\n", "\u{2003}", "\u{1F44D}\u{1F3FD}", "~"]
    let kinds = [4, 7, 7, 13][random.below(4)]
    var width = 1 + random.below(random.below(20) == 0 ? 520 : 9), height = 1 + random.below(9)
    if random.below(60) == 0 { width = 0 }
    if random.below(60) == 0 { height = 513 }
    let choice = random.below(12), special: [Character] = ["\u{e9}", "\u{1F44D}\u{1F3FD}", "~"]
    let palette = (choice == 0 ? characters : choice < 4 ? special : []).shuffledOnce(&random) + ["a", "b", "K", "#"].filter { _ in random.below(12) > 0 }
    let entries = palette.enumerated().map { (key: $0.element, rgba: UInt32(random.below(1 << 32)) &+ UInt32($0.offset)) }
    var data = "", left = width * height
    if random.below(5) == 0 { left += random.below(3) - 1 }
    while left > 0 {
        let character = characters[random.below(kinds)]
        data.append(character)
        if !character.isWhitespace { left -= 1 }
    }
    do {
        let art = try LoomPixelArt.parse(data, width: width, height: height, palette: entries)
        print("parse \(art.width) \(art.height) \(art.palette.count) " + write(art.indices))
        print("encode " + write(Array(art.encoded().utf8)))
        print("rgba " + write(art.premultipliedRGBA()))
    } catch {
        var hash = Hash()
        hash.add("\(error)")
        print("parse refused \(hash.value)")
    }
    var color = UInt8(random.below(9))
    let indices = (0..<width * height).map { _ -> UInt8 in
        if random.below(6) == 0 { color = UInt8(random.below(random.below(200) == 0 ? 191 : 9)) }
        return color
    }
    let art = LoomPixelArt(width: width, height: height, palette: (0..<random.below(300)).map { _ in UInt32(random.below(1 << 32)) }, indices: indices)
    print("rgba " + write(art.premultipliedRGBA()))
    var text = art.encoded()
    print("encode " + write(Array(text.utf8)))
    if random.below(3) == 0 && !text.isEmpty {
        var bytes = Array(text.unicodeScalars)
        bytes[random.below(bytes.count)] = ["0", "1", "9", "A", "C", "z", " ", "\u{e9}"][random.below(8)]
        text = String(String.UnicodeScalarView(bytes))
    }
    print("decode " + write(LoomPixelArt.decode(text, width: width, height: height, colors: random.below(9) == 0 ? random.below(63) : 61)))
    let digits: [Character] = ["0", "7", "9", "a", "F", "c", "#", "+", "g", "\u{ff11}"]
    let tint = (random.below(2) == 0 ? "#" : "") + String((0..<[3, 4, 6, 8, random.below(10)][random.below(5)]).map { _ in digits[random.below(random.below(8) == 0 ? 10 : 6)] })
    print("color \(LoomPixelArt.color(tint).map { String($0) } ?? "none")")
}

extension Collection {
    func shuffledOnce(_ random: inout Random) -> [Element] {
        var list = Array(self)
        for index in list.indices { list.swapAt(index, random.below(list.count)) }
        return list
    }
}

final class World: LoomPlatformerWorld {
    struct Box {
        var low: SIMD2<Float>, high: SIMD2<Float>, oneWay: Bool, velocity: SIMD2<Float>
    }

    var boxes: [Box] = []
    var ramps: [(normal: SIMD2<Float>, distance: Float)] = []
    var wild: Random?
    var hash = Hash()
    var casts = 0
    var keeps = true

    func cast(halfSize: SIMD2<Float>, from: SIMD2<Float>, by way: SIMD2<Float>, oneWay: Bool) -> LoomCastHit? {
        if keeps {
            casts += 1
            hash.add(from)
            hash.add(way)
            hash.add(oneWay)
        }
        if wild != nil {
            guard wild!.below(3) > 0 else { return nil }
            let normals = [SIMD2<Float>(0, -1), SIMD2(1, 0), SIMD2(-1, 0), SIMD2(0.6, -0.8), SIMD2(-0.8, -0.6), SIMD2(0, 1)]
            let normal = wild!.below(20) == 0 ? wild!.pair(-1, 1, 4) : normals[wild!.below(6)]
            let fraction = wild!.value(0, 1, 60), velocity = wild!.pair(-3, 3, 60), body = Int32(wild!.below(9))
            return LoomCastHit(fraction: fraction, normal: normal, body: body, velocity: velocity, oneWay: wild!.below(3) == 0)
        }
        var best: LoomCastHit?
        for (index, box) in boxes.enumerated() where !box.oneWay || oneWay {
            let low = box.low - halfSize, high = box.high + halfSize
            if from.x > low.x && from.x < high.x && from.y > low.y && from.y < high.y {
                if box.oneWay { continue }
                return LoomCastHit(fraction: 0, normal: SIMD2(0, way.y > 0 ? -1 : 1), body: Int32(index))
            }
            var enter = -Float.infinity, leave = Float.infinity, normal = SIMD2<Float>(0, 0), misses = false
            for axis in 0..<2 {
                if abs(way[axis]) < 1e-12 {
                    if from[axis] <= low[axis] || from[axis] >= high[axis] { misses = true }
                    continue
                }
                let first = (low[axis] - from[axis]) / way[axis], second = (high[axis] - from[axis]) / way[axis]
                let near = first > second ? second : first, far = first > second ? first : second
                if near > enter {
                    enter = near
                    normal = SIMD2(0, 0)
                    normal[axis] = first > second ? 1 : -1
                }
                if far < leave { leave = far }
            }
            if misses || enter > leave || enter < 0 || enter > 1 || (box.oneWay && normal.y > -0.5) { continue }
            if best == nil || enter < best!.fraction {
                best = LoomCastHit(fraction: enter, normal: normal, body: Int32(index), velocity: box.velocity, oneWay: box.oneWay)
            }
        }
        for (index, ramp) in ramps.enumerated() {
            let closing = -(ramp.normal.x * way.x + ramp.normal.y * way.y)
            guard closing > 1e-6 else { continue }
            let corner = SIMD2(ramp.normal.x < 0 ? from.x + halfSize.x : from.x - halfSize.x, from.y + halfSize.y)
            let distance = ramp.distance + ramp.normal.x * corner.x + ramp.normal.y * corner.y
            guard distance >= 0, distance <= closing, best == nil || distance / closing < best!.fraction else { continue }
            best = LoomCastHit(fraction: distance / closing, normal: ramp.normal, body: Int32(100 + index))
        }
        return best
    }
}

func level(_ random: inout Random, _ count: Int) -> World {
    let world = World()
    world.boxes = [.init(low: SIMD2(-60, 10), high: SIMD2(60, 12), oneWay: false, velocity: SIMD2(0, 0))]
    for _ in 0..<count {
        let x = random.between(-20, 20), y = random.between(2, 10), wide = random.between(0.2, 6), thin = random.below(2) == 0
        let velocity = random.below(3) == 0 ? random.pair(-2, 2, 1 << 40) : SIMD2<Float>(0, 0)
        world.boxes.append(.init(low: SIMD2(x, y), high: SIMD2(x + wide, y + (thin ? 0.1 : random.between(0.2, 3))), oneWay: thin, velocity: velocity))
    }
    for _ in 0..<random.below(3) {
        let normal = [SIMD2<Float>(-0.6, -0.8), SIMD2(0.6, -0.8), SIMD2(-0.8, -0.6), SIMD2(0.28, -0.96)][random.below(4)]
        world.ramps.append((normal: normal, distance: random.between(4, 14)))
    }
    return world
}

func platformer(_ random: inout Random) {
    let world = level(&random, random.below(14))
    if random.below(5) == 0 { world.wild = Random(state: random.state | 1) }
    let odds = random.below(4) == 0 ? 60 : 1 << 40
    var tuning = LoomPlatformerTuning()
    if random.below(2) == 0 {
        tuning.speed = random.value(0, 12, odds)
        tuning.acceleration = random.value(0, 100, odds)
        tuning.airAcceleration = random.value(0, 60, odds)
        tuning.jumpSpeed = random.value(0, 20, odds)
        tuning.coyoteTime = random.value(-0.05, 0.2, odds)
        tuning.jumpBuffer = random.value(-0.05, 0.2, odds)
        tuning.slopeDegrees = random.value(-5, 95, odds)
        tuning.snap = random.value(0, 0.4, odds)
        tuning.airJumps = random.below(4) - 1
        tuning.skin = [0, 0.01, 0.001, random.value(0, 0.05, odds)][random.below(4)]
        tuning.dropTime = random.value(0, 0.4, odds)
        tuning.maxFallSpeed = random.value(5, 40, odds)
    }
    world.hash.add(tuning.slopeCos)
    world.hash.add(tuning.slopeDegrees)
    let half = SIMD2(random.value(0.1, 0.6, odds), random.value(0.1, 0.9, odds)), dt = 1 / Float([30, 60, 120, 240][random.below(4)])
    let gravity = random.value(5, 50, odds)
    var state = LoomPlatformerState(position: random.pair(-15, 8, odds)), input = LoomPlatformerInput()
    var grounded = 0, jumps = 0, landings = 0, walls = 0, drops = 0
    for frame in 0..<240 {
        if random.below(20) == 0 { input.move = [0, 1, -1, 0.5, random.value(-1.5, 1.5, 9)][random.below(5)] }
        if random.below(9) == 0 { input.jump.toggle() }
        if random.below(40) == 0 { input.down.toggle() }
        LoomPlatformer.step(&state, input: input, tuning: tuning, gravity: gravity, halfSize: half, dt: random.below(200) == 0 ? floats[random.below(floats.count)] : dt, world: world)
        for index in world.boxes.indices {
            world.boxes[index].low += world.boxes[index].velocity * dt
            world.boxes[index].high += world.boxes[index].velocity * dt
        }
        for point in [state.position, state.velocity, state.groundNormal, state.groundVelocity] { world.hash.add(point) }
        for number in [state.coyote, state.buffer, state.drop, state.facing, state.wall, state.landingSpeed] { world.hash.add(number) }
        for flag in [state.grounded, state.groundOneWay, state.jumpHeld, state.rising, state.landed, state.jumped] { world.hash.add(flag) }
        for number in [Int(state.groundBody), state.airJumps, Int(state.mode.rawValue)] { world.hash.add(number) }
        grounded += state.grounded ? 1 : 0
        jumps += state.jumped ? 1 : 0
        landings += state.landed ? 1 : 0
        walls += state.wall != 0 ? 1 : 0
        drops += state.drop > 0 ? 1 : 0
        if frame % 60 == 59 { print("platformer \(world.casts) \(grounded) \(jumps) \(landings) \(walls) \(drops) \(world.hash.nans) \(world.hash.value)") }
    }
}

func answers(_ count: Int, _ seed: UInt64) {
    var random = Random(state: seed)
    for _ in 0..<count {
        _ = random.below(2)
        var own = random
        camera(&own)
        clock(&random)
        sprites(&random)
        pixels(&random)
        platformer(&random)
        fflush(stdout)
    }
}

func report(_ name: String, _ count: Int, _ calls: Int, _ work: () -> Void) {
    let times = (0..<count).map { _ -> Double in
        let start = DispatchTime.now().uptimeNanoseconds
        work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / Double(calls)
    }.sorted()
    print("\(name) \(times[count / 2]) \(times[count - 1])")
}

var sink: Float = 0

func measure(_ only: String, _ scale: Int) {
    var random = Random(state: 1)
    func wants(_ name: String) -> Bool { only == "all" || only == name }
    let targets = (0..<4096).map { _ in random.point(-300, 300, 1 << 40) }
    for (name, looks, shakes, moves) in [("camera-still", false, false, false), ("camera-moving", false, false, true), ("camera-ahead", true, false, true), ("camera-shaking", true, true, true)] where wants(name) {
        var rig = LoomCameraRig()
        rig.boundsMin = SIMD3(-250, -250, 0)
        rig.boundsMax = SIMD3(250, 250, 0)
        rig.viewHalf = SIMD3(50, 30, 0)
        if looks { rig.lookAhead = SIMD3(0.3, 0.1, 0) }
        report(name, 200 * scale, 4096) {
            for target in targets {
                if shakes { rig.shake(0.1) }
                rig.step(target: moves ? target : targets[0], velocity: looks ? target : .zero, dt: 1 / 120)
                sink += rig.interpolated(0.5).x
            }
        }
    }
    if wants("clock") {
        var clock = LoomFixedClock(hz: 120)
        report("clock", 200 * scale, 4096) { for index in 0..<4096 { sink += Float(clock.advance(index % 7 == 0 ? 0.021 : 0.0166)) + clock.alpha } }
    }
    let clips = [
        LoomSpriteClip(name: "run", frames: Array(0..<8), fps: 12, events: [LoomSpriteEvent(frame: 1, name: "step"), LoomSpriteEvent(frame: 5, name: "step")]),
        LoomSpriteClip(name: "held", frames: Array(0..<8), holds: [0.1, 0.2, 0.05, 0.1, 0.1, 0.3, 0.1, 0.1]),
    ]
    let sheet = LoomSpriteSheet(image: "hero", frameWidth: 16, frameHeight: 16, columns: 8, clips: clips)
    for (clip, name) in ["sprites-even", "sprites-held"].enumerated() where wants(name) {
        var animators = (0..<4096).map { index -> LoomSpriteAnimator in
            var animator = LoomSpriteAnimator(clip: clip)
            animator.seek(Double(index) / 4096, sheet: sheet)
            return animator
        }
        report(name, 200 * scale, 4096) {
            for index in animators.indices {
                animators[index].advance(1 / 120, sheet: sheet, event: { _, _ in sink += 1 }, ended: { _ in })
                sink += Float(animators[index].frame(in: sheet))
            }
        }
    }
    if wants("sprites-seek") {
        var animator = LoomSpriteAnimator()
        report("sprites-seek", 200 * scale, 4096) {
            for index in 0..<4096 {
                animator.seek(Double(index) / 100, sheet: sheet)
                sink += Float(animator.time)
            }
        }
    }
    for (name, count) in [("platformer-6", 6), ("platformer-40", 40)] where wants(name) {
        let world = level(&random, count)
        world.keeps = false
        let tuning = LoomPlatformerTuning()
        var state = LoomPlatformerState(position: SIMD2(0, 0))
        report(name, 200 * scale, 4096) {
            for index in 0..<4096 {
                let input = LoomPlatformerInput(move: index % 900 < 450 ? 1 : -1, jump: index % 90 < 20)
                LoomPlatformer.step(&state, input: input, tuning: tuning, gravity: 30, halfSize: SIMD2(0.4, 0.5), dt: 1 / 120, world: world)
                sink += state.position.x
            }
        }
    }
    let side = 256, keys = Array("abcdefghijklmnop")
    var color = 0
    let rows = (0..<side).map { _ in String((0..<side).map { _ -> Character in
        if random.below(4) == 0 { color = random.below(17) }
        return color == 16 ? "." : keys[color]
    }) }.joined(separator: "\n")
    let palette = keys.map { (key: $0, rgba: UInt32(random.below(1 << 32))) }
    let art = try! LoomPixelArt.parse(rows, width: side, height: side, palette: palette), text = art.encoded()
    if wants("pixels-parse") { report("pixels-parse", 60 * scale, 1000) { sink += Float(try! LoomPixelArt.parse(rows, width: side, height: side, palette: palette).width) } }
    if wants("pixels-encode") { report("pixels-encode", 60 * scale, 1000) { sink += Float(art.encoded().utf8.count) } }
    if wants("pixels-decode") { report("pixels-decode", 60 * scale, 1000) { sink += Float(LoomPixelArt.decode(text, width: side, height: side, colors: 17)!.count) } }
    if wants("pixels-rgba") { report("pixels-rgba", 60 * scale, 1000) { sink += Float(art.premultipliedRGBA().count) } }
    if sink == 0.123 { print("nothing") }
}

if let count = Int(CommandLine.arguments[1]) { answers(count, UInt64(CommandLine.arguments[2])!) } else { measure(CommandLine.arguments[1], Int(CommandLine.arguments[2])!) }
