import Foundation
import LoomCore

func bits(_ values: [Double]) -> String { values.map { String($0.bitPattern) }.joined(separator: ",") }
func bytes(_ values: [UInt8]?) -> String { values.map { $0.map(String.init).joined(separator: ",") } ?? "-" }
func box(_ r: CGRect) -> String { bits([r.origin.x, r.origin.y, r.size.width, r.size.height]) }
func path(_ steps: [MetalGlassPathSDF.Step]) -> String {
    steps.map {
        switch $0 {
        case let .move(a): "0:" + bits(a)
        case let .line(a): "1:" + bits(a)
        case let .quad(a, b): "2:" + bits(a + b)
        case let .cubic(a, b, c): "3:" + bits(a + b + c)
        case .close: "4:"
        }
    }.joined(separator: ";")
}

while let line = readLine() {
    var fields = line.split(separator: " ").makeIterator()
    func int() -> Int { Int(fields.next()!)! }
    func double() -> Double { Double(bitPattern: UInt64(fields.next()!)!) }
    func float() -> Float { Float(bitPattern: UInt32(fields.next()!)!) }
    func vector(_ count: Int) -> (content: VectorContent, node: VectorNode) {
        var content = VectorContent(), node = VectorNode()
        for _ in 0..<count {
            let verb = VectorVerb(rawValue: UInt8(int()))!
            content.verbs.append(verb.rawValue)
            for _ in 0..<(verb.pointCount * 2) { content.points.append(float()) }
        }
        node.verbCount = Int32(count)
        return (content, node)
    }
    let kind = int(), width = int(), height = int(), scale = double()
    let rect = CGRect(x: double(), y: double(), width: double(), height: double())
    if kind == 0 {
        let rings = (0..<int()).map { _ in (0..<int()).map { _ in (x: double(), y: double()) } }
        print(bytes(GlassOutlineGeometry.coverage(rings, rect: rect, scale: scale, width: width, height: height)))
    } else {
        let origin = CGPoint(x: double(), y: double())
        let source = vector(int()), frameCount = int()
        let frame = frameCount >= 0 ? vector(frameCount) : nil
        let bounds = GlassOutlineGeometry.bounds(source.content, source.node).map(box) ?? "-"
        if let fitted = GlassOutlineGeometry.fit(source.content, source.node, into: rect, frame: frame) {
            let outline = GlassOutlineGeometry.outline(steps: fitted.steps, box: fitted.box, rect: rect, origin: origin, scale: scale)
            print([bounds, box(fitted.box), path(fitted.steps), bits(outline.box), bits(outline.rect), path(outline.steps), bytes(outline.coverage?(width, height))].joined(separator: "|"))
        } else {
            print(bounds + "|-")
        }
    }
}
