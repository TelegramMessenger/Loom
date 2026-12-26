import Foundation
@testable import LoomCore

func emit(_ values: [Double], _ flags: [Bool] = []) {
    print((values.map { String($0.bitPattern, radix: 16) } + flags.map { $0 ? "1" : "0" }).joined(separator: " "))
}

func bits(_ frame: CGRect) -> [Double] {
    [frame.origin.x, frame.origin.y, frame.size.width, frame.size.height]
}

func flexCases() {
    let shape = CGRect(x: -50, y: -50, width: 100, height: 100)
    for (width, height) in [(0.0, 0.0), (37, 70), (94.6667, 70), (512, 1), (1024, 2048)] {
        var flex = GlassLensFlex()
        let size = CGSize(width: width, height: height)
        for i in 0..<240 {
            let time = Double(i) / 60 + (i > 80 ? 0.1 : 0)
            let center = i < 120 ? Double((i * i * 27) % 457) : 300
            let shown = flex.apply(to: shape, at: time)
            emit(bits(shown), [flex.isSettled(at: time)])
            flex.follow(center + shown.midX, from: 111.67, size: size, lifted: i < 160, at: time, period: 1.0 / 60)
        }
    }
}

for value in [-Double.infinity, -100, -0.0, 0, 0.75, 1.1, 1.15, 1.2, 100, .infinity, .nan] {
    emit([GlassLensFlex.soft(value, in: 0.75...1.15)])
}
for center in [-Double.infinity, -1.00001, -1, -0.0, 1, 1.00001, .infinity, .nan] {
    for (from, to) in [(0.0, 1.0), (1, 0), (0.5, 0.75), (1, 1)] {
        let move = GlassLensMotion.spring(centerDelta: center, from: from, to: to)
        let tab = GlassLensMotion.tab(from: from, to: to)
        emit([move, tab.position, tab.size, tab.optics].flatMap { [$0.response, $0.dampingFraction] })
    }
}
flexCases()

var state: UInt64 = 11
func draw(_ limit: Int) -> Int {
    state = state &* 6364136223846793005 &+ 1442695040888963407
    return Int((state >> 32) % UInt64(limit))
}
func rect(_ i: Int) -> CGRect {
    let x = Double(draw(3001) - 1500) / 8, y = Double(draw(2001) - 1000) / 8
    let w = Double(draw(1201)) / 8, h = Double(draw(801)) / 8
    return CGRect(x: x, y: y, width: i % 11 == 0 ? -w : w, height: i % 13 == 0 ? -h : h)
}

for mode in 0..<6 {
    for run in 0..<48 {
        var lens = LoomGlassLensSprings(followsTabs: mode % 2 != 0)
        lens.place(rect(run), progress: 0)
        var grid = MetalGlassSegmentedLens.FrameGrid(origin: 0, period: 1.0 / 60)
        for i in 0..<96 {
            let time = Double(i) / 60
            let goal = rect(i)
            if i % 3 == 0 || i % 7 == 0 {
                lens.move(to: goal, progress: Double(draw(5)) / 4, receipt: time + Double(draw(3)) / 600)
            }
            if i % 29 == 13 { lens.remove() }
            if i % 39 == 21 { lens.place(goal, progress: 0.5) }
            let useGrid = mode >= 4
            if useGrid {
                grid.noteFrame(target: time, timestamp: time - 1.0 / 60)
                lens.startQueued(replaying: false, grid: grid, timerTime: 99)
            } else if mode >= 2 {
                lens.startQueued(replaying: false, grid: nil, timerTime: i % 5 == 0 ? nil : time)
            } else if run % 2 == 0 {
                lens.start(until: time)
            } else {
                lens.startQueued(replaying: true, grid: nil, timerTime: nil)
            }
            let selected = useGrid ? grid : nil
            let plain = lens.frame(at: time, grid: selected)
            let flexed = lens.flexed(plain, at: time, grid: selected) { $0.midX - $0.midY / 8 }
            emit(bits(plain) + bits(flexed) + [lens.progress(at: time, grid: selected), lens.optics(at: time, grid: selected)], [lens.isSettled(at: time), lens.isPlaced])
        }
    }
}
