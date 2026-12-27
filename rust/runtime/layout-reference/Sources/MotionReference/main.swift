import CLoomStubs
import Foundation
@testable import LoomCore
@testable import LoomRenderer
import LoomGeometry

final class Cells: TextMeasurer {
    func measureText(_ e: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: e.style.text.utf16.count * 8, height: 16) }
    func imageSize(_ e: Element) -> CGSize { CGSize(width: 16, height: 16) }
}

struct Random {
    var state: UInt64
    mutating func below(_ n: Int) -> Int {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return Int((z ^ (z >> 31)) % UInt64(n))
    }
    mutating func pick<T>(_ items: [T]) -> T { items[below(items.count)] }
}

func text(_ values: [Double]) -> String { values.map { String(($0 == 0 ? 0 : $0).bitPattern, radix: 16) }.joined(separator: ",") }

extension Ink {
    var parts: [Double] { [r, g, b, a] }
}

final class Page {
    let session: LoomLayoutSession, painter: Painter, size = CGSize(width: 300, height: 400)
    var root: Element

    init(_ data: Data, rightToLeft: Bool, trust: LoomTrust) throws {
        let images = try Images(icons: nil, media: nil)
        let type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
        session = LoomLayoutSession(document: try Document(data: data, limits: .bundled), measurer: Cells(), trust: trust, visibleRowsOnly: true)
        session.engine.scale = 2
        session.engine.rightToLeft = rightToLeft
        session.hostRules.rowKeep = 4
        painter = Painter(type: type, images: images, document: session.runtime.document)
        if let duration = session.runtime.document.meta["structuralAnimation"]?.asFiniteDouble { session.structuralAnimation = duration }
        painter.animations.limits = .of(trust)
        painter.trusted = trust == .app
        painter.follow(session)
        root = session.layout(in: size)
    }

    func frame(_ time: Double) -> (wake: Double?, rows: [String]) {
        root = session.layout(in: size)
        painter.time = time
        let wake = painter.paint(root, size: size, background: .clear)
        var rows: [String] = []
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { rows.append(row(e)) }
            e.children.forEach(visit)
        }
        visit(root)
        return (wake, rows)
    }

    func row(_ e: Element) -> String {
        if !painter.animations.covers(e) || sequence(first: e, next: \.parent).contains(where: { $0.style.hidden }) {
            let f = e.layerFrame
            return "\(e.style.id) 0 f=" + text([f.minX, f.minY, f.width, f.height].map(Double.init))
        }
        let (look, running) = painter.shown(e), f = look.frame, turn = look.turn, radii = look.radii
        var parts = [
            "f=" + text([f.minX, f.minY, f.width, f.height].map(Double.init)),
            "o=" + text([look.opacity]),
            "t=" + text([turn.sx, turn.sy, turn.angle, turn.x, turn.y]),
            "r=" + text([radii.tl, radii.tr, radii.br, radii.bl]),
            "b=" + text([look.border]),
        ]
        if let ink = look.fill.ink { parts.append("i=" + text(ink.parts)) }
        if let ink = look.edge.ink { parts.append("e=" + text(ink.parts)) }
        if let blur = look.blur { parts.append("l=" + text([blur])) }
        if let trim = look.pathStroke { parts.append("s=" + text([trim.start, trim.end])) }
        if let width = look.strokeWidth { parts.append("w=" + text([width])) }
        if let phase = look.dashPhase { parts.append("p=" + text([phase])) }
        if let strength = look.shadowOpacity { parts.append("k=" + text([strength])) }
        if let shadow = look.shadow { parts.append("h=" + text([Double(shadow.opacity), Double(shadow.radius), Double(shadow.offset.width), Double(shadow.offset.height)])) }
        return "\(e.style.id) \(running ? 1 : 0) " + parts.joined(separator: " ")
    }
}

func printWallpaper() {
    let colors: [[Float]] = [[0.5, 0.6, 0.5], [1, 0.96, 0.77], [0.2, 0.43, 0.33], [0.98, 0.89, 0.49]]
    let motion = LoomWallpaperMotion()
    let moments: [(Int, Int, Double, Double, Double)] = [(4, 0, 0, 240, 120), (4, 1, 1, 240, 120), (4, 1, 1.1, 240, 120), (4, 1, 1.17, 100, 300), (4, 3, 1.3, 100, 300), (4, 3, 1.33, 100, 300), (4, 3, 2, 100, 300), (3, -2, 2.1, 9.5, 12), (3, 11, 2.2, 9.5, 12), (3, 11, 2.36, 9.5, 12)]
    for (count, phase, time, width, height) in moments {
        guard let (picture, moving) = motion.picture(colors: Array(colors.prefix(count)), phase: phase, duration: 0.5, in: CGSize(width: width, height: height), at: time) else { continue }
        let bytes = picture.bgra.map { String(format: "%02x", $0) }.joined()
        print(count, phase, time, width, height, picture.width, picture.height, moving, bytes)
    }
}

let arguments = CommandLine.arguments
if arguments.count == 2, arguments[1] == "wallpaper" {
    printWallpaper()
    exit(0)
}
let folder = URL(fileURLWithPath: arguments[1])
let handlers = arguments[2].split(separator: ",").map(String.init)
let runs = Int(arguments[4])!, steps = Int(arguments[5])!
var random = Random(state: UInt64(arguments[3])!)
let data = try Data(contentsOf: folder.appendingPathComponent("page.loomb"))
print("page " + data.map { String(format: "%02x", $0) }.joined())

for run in 0..<runs {
    let rightToLeft = run % 3 == 2, isUntrusted = run % 4 == 3
    let page = try Page(data, rightToLeft: rightToLeft, trust: isUntrusted ? .untrusted : .app)
    print("open \(rightToLeft) \(isUntrusted)")
    var time = 1.0
    for _ in 0..<steps {
        var line = ""
        for _ in 0..<random.pick([0, 0, 0, 0, 1, 1, 2]) {
            let handler = random.pick(handlers), value = random.below(4)
            _ = page.session.runtime.handle(handler, [.int(value)])
            line += "do \(handler) \(value);"
        }
        time += random.pick([0.008, 0.016, 0.016, 0.05, 0.2])
        let frame = page.frame(time)
        print("step \(time) \(line)")
        for row in frame.rows { print(row) }
        print("wake \(frame.wake.map { "\($0)" } ?? "-")")
    }
}
