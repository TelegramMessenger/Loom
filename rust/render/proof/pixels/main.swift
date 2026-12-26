import CLoomHost
import Foundation
@testable import LoomRenderer

let arguments = CommandLine.arguments
let bench = arguments[1] == "--bench"
let rows = bench ? [] : try String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ") }

var textBlocks: [Int: UInt32] = [:]
var pictures: [Int: UInt32] = [:]

func draw(_ range: Range<Int>, _ canvas: Canvas) {
    var index = range.lowerBound
    while index < range.upperBound {
        let row = rows[index]
        index += 1
        func n(_ column: Int) -> Double { Double(row[column])! }
        func color(_ column: Int) -> Ink { Ink(rgba: UInt32(row[column], radix: 16)!) }
        func rect() -> CGRect { CGRect(x: n(1), y: n(2), width: n(3), height: n(4)) }
        func group(_ count: Int) -> Range<Int> {
            defer { index += count }
            return index..<(index + count)
        }
        switch row[0] {
        case "quad", "glass", "gradient":
            let gradient: Gradient? = row[0] == "gradient" ? Gradient(stops: stride(from: 10, to: row.count, by: 2).map { (n($0), color($0+1)) }, angle: n(9)) : nil
            canvas.fill(rect(), Radii(n(5)), color(6), gradient: gradient, border: n(7), borderInk: color(8))
        case "text":
            let key = index - 1
            if textBlocks[key] == nil {
                let face = String(row[4]), first = String(row[5]), second = String(row[7])
                loom_text_begin()
                loom_text_span(first,face,Float(n(3)),400,0,color(6).packed,0,0)
                loom_text_span(second,face,Float(n(3)),700,0,color(8).packed,0,0)
                loom_text_base(face,Float(n(3)),400,0,color(6).packed)
                loom_text_line(0,UInt32(first.utf8.count + second.utf8.count),false,0,0)
                textBlocks[key] = loom_text_end()
            }
            loom_text_paint(textBlocks[key]!,0,Float(n(1)),Float(n(2)),1,Float(canvas.alpha),false,0)
        case "picture":
            let key = index - 1
            if pictures[key] == nil {
                let rgba = (6..<10).flatMap { column -> [UInt8] in
                    let v = UInt32(row[column], radix: 16)!
                    return [24,16,8,0].map { UInt8(truncatingIfNeeded: v >> $0) }
                }
                let handle = loom_image_create()
                precondition(loom_image_show(handle,2,2,rgba,rgba.count))
                pictures[key] = handle
            }
            let x = Float(n(1)), y = Float(n(2)), w = Float(n(3)), h = Float(n(4)), r = Float(n(5))
            precondition(loom_image_paint(pictures[key]!,0,x,y,w,h,x,y,w,h,r,r,r,r,0,Float(canvas.alpha),1))
        case "radial", "conic":
            var gradient = Gradient(stops: stride(from: 11, to: row.count, by: 2).map { (n($0), color($0+1)) }, angle: n(10))
            if row[0] == "radial" {
                let frame = rect()
                gradient.radial = (CGPoint(x: frame.minX + n(6)*frame.width, y: frame.minY + n(7)*frame.height), CGSize(width:n(8)*frame.width,height:n(9)*frame.height))
            } else { gradient.conic = CGPoint(x:n(6),y:n(7)) }
            canvas.fill(rect(), Radii(n(5)), nil, gradient: gradient)
        case "edge":
            let left = (8.5 + n(2) / 2048) / canvas.scale
            let right = (20.5 + n(2) / 2048) / canvas.scale
            loom_quad(Float(left), Float(n(1)*2), Float(right-left),2,0,0,0,0,0xffffffff,0,0)
        case "shadow":
            canvas.shadow(rect(), radius: n(5), dx: n(6), dy: n(7), blur: n(8), color(9))
        case "clip":
            let inner = group(Int(row[5])!)
            canvas.clipped(to: Area(rect())) { draw(inner, $0) }
        case "rounded":
            let inner = group(Int(row[6])!)
            let r = Float(n(5))
            loom_clip_push(Float(n(1)),Float(n(2)),Float(n(3)),Float(n(4)))
            loom_round_begin()
            draw(inner, canvas)
            loom_round_end(Float(n(1)),Float(n(2)),Float(n(3)),Float(n(4)),r,r,r,r,false)
            loom_clip_pop()
        case "opacity":
            let inner = group(Int(row[2])!)
            let faded = canvas.moved(0, 0, opacity: n(1))
            if !faded.faded({ draw(inner, $0); return true }) { draw(inner, faded) }
        case "blur":
            let inner = group(Int(row[2])!)
            loom_blur_begin()
            draw(inner, canvas)
            precondition(loom_blur_end(Float(n(1))))
        case "transform":
            let inner = group(Int(row[7])!)
            precondition(loom_turn_begin())
            draw(inner, canvas)
            precondition(loom_turn_end(Float(n(1)),Float(n(2)),Float(n(3)),Float(n(4)),Float(n(5)),Float(n(6)),Float(canvas.alpha)))
        default: fatalError("unknown drawing command")
        }
    }
}

var boxes: [(CGRect, Ink)] = []
if bench {
    for i in 0..<4096 {
        let x = Double(i % 92) + 0.25
        let y = Double((i / 92) % 68) + 0.5
        let packed = (UInt32(i) &* 2654435761) | 255
        boxes.append((CGRect(x: x, y: y, width: 3.5, height: 2.25), Ink(rgba: packed)))
    }
}
var timings: [UInt64] = []
let captured = loom_host_capture(arguments[2], 96, 72, Float(arguments[3])!, { _, _, scale, _ in
    var canvas = Canvas()
    canvas.scale = Double(scale)
    if bench {
        let start = DispatchTime.now().uptimeNanoseconds
        for (rect, ink) in boxes { canvas.fill(rect, ink) }
        timings.append(DispatchTime.now().uptimeNanoseconds - start)
    } else { draw(rows.indices, canvas) }
}, { _,_,_,_,_,_ in }, { _,_,_,_,_ in }, { _,_,_ in }, { index in bench && index < 30 })
precondition(captured)
for handle in textBlocks.values { loom_text_free(handle) }
for handle in pictures.values { loom_image_close(handle) }
if bench { print(timings.map(String.init).joined(separator: " ")) }
