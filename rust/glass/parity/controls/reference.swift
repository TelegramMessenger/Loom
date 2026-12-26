import Foundation
@testable import LoomCore

func emit(_ key: String, _ values: [Double]) {
    print(key + " " + values.map { String($0.bitPattern, radix: 16) }.joined(separator: " "))
}

func fields(_ r: CGRect) -> [Double] {
    [r.origin.x, r.origin.y, r.size.width, r.size.height]
}

func fields(_ s: MetalGlassPress.State) -> [Double] {
    [s.scale, s.glowCenter.x, s.glowCenter.y, s.glowSize, s.glowBaseSize, s.glowLimit,
     s.glowIsWhite ? 1 : 0, s.glowOpacity, s.bigGlowOpacity, s.active ? 1 : 0]
}

func fields(_ s: MetalGlassSegmentedLens.State) -> [Double] {
    fields(s.rect) + [s.p, s.labelScale, s.lifted ? 1 : 0, Double(s.selected), s.animating ? 1 : 0,
                      Double(s.pillLayers), s.clonesGrouped ? 1 : 0, s.lensScale.width, s.lensScale.height] + fields(s.platter)
}

var seed: UInt64 = 0x5a17_2026
func nextNumber() -> Double {
    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Double(seed >> 40) / 16_777_216
}

let springs: [MetalGlassSpring] = [.lift, .drop, .move, .flexPress, .platterPress, .glowRelease,
    .init(response: 0.16, dampingFraction: 1), .init(response: 0.16, dampingFraction: 1 - 1e-9),
    .init(response: 0.16, dampingFraction: 1 + 1e-9)]
for (i, spring) in springs.enumerated() {
    emit("parameters/\(i)", [spring.omega0, spring.stiffness, spring.damping])
    for (j, t) in [-1.0, -0.0, 0, 0.0005, 1.0 / 300, 0.25, 1, 5, 20].enumerated() {
        let e = spring.evaluate(d0: -2.5, v0: 0.75, tau: t)
        emit("spring/\(i)/\(j)", [e.d, e.v])
    }
    emit("settle/\(i)", [spring.settleTime(d0: -2.5, v0: 0.75, eps: 0.001)])
}

for i in 0..<512 {
    let w = 30 + 301 * nextNumber(), d = 30 * nextNumber() - 15, v = 80 * nextNumber() - 40, t = nextNumber() * 2
    let spring = i.isMultiple(of: 2) ? MetalGlassSpring.flex(width: w) : springs[i % springs.count]
    let e = spring.evaluate(d0: d, v0: v, tau: t)
    emit("random-spring/\(i)", [e.d, e.v, spring.settleTime(d0: d, v0: v, eps: 0.0001)])
    let color = [nextNumber(), nextNumber(), nextNumber(), nextNumber()]
    emit("random-tint/\(i)", MetalGlassTintRule.matrix(color: color, dark: i & 1 != 0, clear: i & 2 != 0, keyWindow: i & 4 != 0))
}

for (i, color) in [[Double](), [0], [0, 0], [0, 0, 0], [1, 1, 1], [0.5, 0.5, 0.5, 0],
                  [0.2, 0.2, 0.20034, 1], [0.2, 0.2, 0.20036, 1], [-1, 2, 0, 0.5],
                  [0, -0.0, 0, 0], [-0.0, 0, 0, 0]].enumerated() {
    for mask in 0..<8 {
        emit("tint/\(i)/\(mask)", MetalGlassTintRule.matrix(color: color, dark: mask & 1 != 0, clear: mask & 2 != 0, keyWindow: mask & 4 != 0))
    }
}

var springValue = MetalGlassSpringValue(0, spring: .move)
springValue.retarget(10, spring: .move, at: 1, quantum: 1.0 / 300)
springValue.end(after: 0.06)
for (i, t) in [0.999, 1, 1.001, 1.003, 1.004, 1.05, 1.061, 2].enumerated() {
    emit("value/\(i)", [springValue.value(at: t), springValue.rawValue(at: t), springValue.velocity(at: t),
                       springValue.value(at: t, steps: 2), springValue.rawValue(at: t, steps: 20),
                       springValue.ended(at: t) ? 1 : 0, springValue.ended(at: t, steps: 20) ? 1 : 0])
}

for (i, size) in MetalGlassSegmentSize.allCases.enumerated() {
    let l = MetalGlassSegmentedLayout(labels: ["A", "Medium", "Long"], advances: [8.6, 49.4, 117.2], size: size)
    emit("layout/\(i)", [l.controlSize.width, l.controlSize.height] + l.textWidths)
    for j in 0..<l.count {
        let a = l.cloneAnchor(j)
        emit("geometry/\(i)/\(j)", fields(l.pillFrames[j]) + fields(l.slotFrame(j)) + fields(l.labelTextBox(j)) + [a.x, a.y])
        for k in 0..<l.count {
            emit("pressed-frame/\(i)/\(j)/\(k)", fields(l.pressedFrame(j, selected: k)) + fields(l.lifted(l.pressedFrame(j, selected: k))))
        }
    }
}

for (i, v) in [[0.0, 0, 0, 0], [0, 0, 10, 12], [-1000, -1000, 20, 21], [14.5, 7.25, 42.5, 50], [90, 98, -5, -4], [50, 60, 36, 36]].enumerated() {
    let r = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    for (j, k) in [0.0, 1, 1.25, 2, 3, 8].enumerated() {
        let a = MetalGlassPress.lensSourceSize(lens: r, scale: k)
        let b = MetalGlassPress.tabLensSourceSize(lens: r, stretch: nil, canvas: [128, 160], scale: k)
        let c = MetalGlassPress.tabLensSourceSize(lens: r, stretch: [0, 0, 0.4, 1.35], canvas: [128, 160], scale: k)
        emit("source-size/\(i)/\(j)", [a.width, a.height, b.width, b.height, c.width, c.height])
    }
}
for (i, width) in [0.0, 40, 100, 100.0001, 151.5, 225, 225.0001, 1000].enumerated() {
    let g = MetalGlassPress.glowLevels(width: width), shadow = MetalGlassPress.littleGlowShadow(side: width)
    emit("glow/\(i)", [g.little, g.big, shadow.sigma, shadow.amplitude, MetalGlassPress.glowSide(width: width, height: 60),
                       MetalGlassPress.pressedScale(width: width, height: 110), MetalGlassPress.releaseCutoff(width: width) ?? 0])
}

let frames = (0..<20).map { 1 + Double($0) * 0.00625 }
for (i, lost) in [[], [6], [6, 7], [9], [5]].enumerated() {
    let grid = MetalGlassSegmentedLens.FrameGrid(targets: frames.enumerated().filter { !lost.contains($0.offset) }.map(\.element))!
    emit("grid/\(i)", [grid.origin, grid.period, grid.target(after: frames[4] + 0.0006, frames: 2),
                       grid.deliveredTarget(after: frames[4] + 0.0006, frames: 2),
                       grid.frame(before: frames[6]), grid.frame(after: frames[6])])
}
var liveGrid = MetalGlassSegmentedLens.FrameGrid(origin: 1, period: 0.00625)
var livePress = MetalGlassPress(width: 226, height: 100)
livePress.releaseCutoff = MetalGlassPress.releaseCutoff(width: 226)
livePress.press(at: CGPoint(x: 18, y: 22), time: 1)
livePress.drag(to: CGPoint(x: 52, y: 27), time: 1.004)
for (i, t) in frames.enumerated() {
    liveGrid.noteFrame(target: t, timestamp: t - 0.005, period: 0.00625, limit: 8)
    livePress.follow(liveGrid)
    emit("live/\(i)", fields(livePress.state(at: t)))
}
livePress.endPress(at: CGPoint(x: 18, y: 22), time: 1.42)
emit("live/drop", fields(livePress.state(at: 1.43)))

for i in 0..<32 {
    let size = MetalGlassSegmentSize.allCases[i % 3]
    let l = MetalGlassSegmentedLayout(labels: ["One", "Two", "Three"], advances: [24 + 50 * nextNumber(), 25 + 50 * nextNumber(), 36 + 50 * nextNumber()], size: size)
    let lens = MetalGlassSegmentedLens(layout: l, selected: i % 3)
    if i.isMultiple(of: 2) { lens.frameGrid = .init(origin: 0, period: 0.00625) }
    let p = Double(l.pillFrames[(i + 1) % 3].midX)
    _ = lens.pointerMoved(x: p, time: 0.03)
    lens.mouseDown(x: p, y: 12, time: 0.1)
    for j in 0..<16 {
        let t = 0.11 + Double(j) * 0.023
        if i % 4 != 0 {
            lens.mouseDragged(x: p + (nextNumber() - 0.5) * (l.controlSize.width + 30), y: 7 + nextNumber() * 10, time: t)
        }
        emit("lens/\(i)/\(j)", fields(lens.state(at: t + 0.004)))
    }
    if i % 5 == 0 { lens.cancel(time: 0.55) }
    else { lens.mouseUp(x: p, time: 0.55) }
    if i % 5 == 1 { lens.setSelected((i + 2) % 3, animated: true, time: 0.553, frames: 2) }
    for (j, t) in [0.551, 0.6, 0.8, 1.1, 2.5].enumerated() {
        emit("release/\(i)/\(j)", fields(lens.state(at: t)))
    }
}

for (i, color) in [[Float](repeating: 0.5, count: 4), [1, 0.219608, 0.235294, 1], [0.25, 0.25034, 0.25, 0]].enumerated() {
    let matrix = MetalGlassTintRule.matrix(color: color.map(Double.init), dark: true, clear: false)
    print("f32-tint/\(i) " + matrix.map { String(Float($0).bitPattern, radix: 16) }.joined(separator: " "))
}
for (i, inputs) in [[Float]([-2.5, 0.75, 0.16]), [0, 1, 0], [1, -3, 1]].enumerated() {
    let e = MetalGlassSpring.flexPress.evaluate(d0: Double(inputs[0]), v0: Double(inputs[1]), tau: Double(inputs[2]))
    print("f32-spring/\(i) " + [e.d, e.v].map { String(Float($0).bitPattern, radix: 16) }.joined(separator: " "))
}
