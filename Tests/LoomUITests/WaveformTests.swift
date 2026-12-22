import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class WaveformTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(range: String = "from: lo, to: hi,") throws -> (LoomView, WaveformLayer) {
        let doc = try LoomCompiler.compile("""
        state peaks = []
        state lo = 0
        state hi = 0
        state progress = 0
        state alignment = "center"
        state bar = 2
        state wide = 30
        state unplayed = "#0000ffff"
        state outside = "#ff0000ff"
        state played = "#00ff00ff"
        ZStack(alignment: .topLeading) {
            Waveform(peaks, \(range) progress: progress, color: unplayed, outside: outside, played: played, bars: ["alignment": alignment, "width": bar]).frame(width: wide, height: 20).id("wave")
        }
        """)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 30, height: 20))
        let window = RetinaTestWindow(contentRect: NSRect(x: 0, y: 0, width: 30, height: 20), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.runtime.set("peaks", .list((0 ..< 10).map { .double($0 % 2 == 0 ? 1 : 0.5) }))
        view.runtime.set("lo", .double(6))
        view.runtime.set("hi", .double(24))
        view.updateNow()
        CATransaction.flush()
        let element = try XCTUnwrap(view.element(withId: "wave"))
        let layer = try XCTUnwrap(element.renderObject as? WaveformLayer)
        return (view, layer)
    }

    func testBottomAlignedWaveformKeepsEveryBarOnTheSameBaseline() {
        var drawing = WaveformLayer.Drawing()
        drawing.peaks = [1, 0.5]
        drawing.metrics = WaveformLayer.Metrics(.record(["width": .int(2), "gap": .int(2), "max": .int(10), "alignment": .string("bottom")]))
        drawing.trim = 0 ..< 4
        let bottom = WaveformLayer.bars(drawing, height: 20, width: 8)
        XCTAssertEqual(bottom.inside.boundingBox, CGRect(x: 0, y: 10, width: 2, height: 10))
        XCTAssertEqual(bottom.outside.boundingBox, CGRect(x: 4, y: 15, width: 2, height: 5))

        drawing.metrics.alignsToBottom = false
        let center = WaveformLayer.bars(drawing, height: 20, width: 8)
        XCTAssertEqual(center.inside.boundingBox, CGRect(x: 0, y: 5, width: 2, height: 10))
        XCTAssertEqual(center.outside.boundingBox, CGRect(x: 4, y: 7.5, width: 2, height: 5))
    }

    private func pixel(_ layer: CALayer, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        let scale: CGFloat = 2
        let w = Int(layer.bounds.width * scale), h = Int(layer.bounds.height * scale)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        layer.layoutIfNeeded()
        layer.render(in: ctx)
        let px = Int(x * scale), row = h - 1 - Int(y * scale)
        let i = (row * w + px) * 4
        return Array(data[i ..< i + 3])
    }

    func testBottomAlignedInkSurvivesDetachedRedraw() throws {
        let (view, layer) = try makeView()
        view.runtime.set("alignment", .string("bottom"))
        view.runtime.set("progress", .double(10))
        view.updateNow()
        let parent = try XCTUnwrap(layer.superlayer)
        for detached in [false, true] {
            if detached { layer.removeFromSuperlayer() }
            let played = try XCTUnwrap(layer.sublayers?.first?.sublayers?.first as? WaveformPlayedLayer)
            played.setNeedsDisplay()
            played.displayIfNeeded()
            layer.setNeedsDisplay()
            layer.displayIfNeeded()
            if detached { parent.addSublayer(layer) }
            for x: CGFloat in [1, 7, 13] {
                XCTAssertEqual(pixel(layer, x, 3), [0, 0, 0])
                XCTAssertNotEqual(pixel(layer, x, 18), [0, 0, 0])
            }
        }
    }

    private final class DirectWaveform: CALayer {
        var fills: [(path: CGPath, color: CGColor?)] = []

        override func draw(in ctx: CGContext) {
            if !contentsAreFlipped() {
                ctx.translateBy(x: 0, y: bounds.height)
                ctx.scaleBy(x: 1, y: -1)
            }
            for fill in fills { Self.fill(ctx, fill.path, fill.color) }
        }

        static func fill(_ ctx: CGContext, _ path: CGPath, _ color: CGColor?) {
            guard let color, !path.isEmpty else { return }
            ctx.setFillColor(color)
            ctx.addPath(path)
            ctx.fillPath()
        }
    }

    private func ink(_ layer: CALayer) throws -> Data {
        let scale = layer.contentsScale
        let width = Int((layer.bounds.width * scale).rounded(.up)), height = Int((layer.bounds.height * scale).rounded(.up))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.scaleBy(x: scale, y: scale)
        layer.render(in: ctx)
        return try XCTUnwrap(ctx.makeImage()?.dataProvider?.data as Data?)
    }

    private func directInk(like layer: CALayer, _ fills: [(path: CGPath, color: CGColor?)]) throws -> Data {
        let direct = DirectWaveform()
        direct.fills = fills
        direct.contentsScale = layer.contentsScale
        direct.frame = CGRect(origin: .zero, size: layer.bounds.size)
        layer.superlayer?.addSublayer(direct)
        defer { direct.removeFromSuperlayer() }
        direct.setNeedsDisplay()
        direct.displayIfNeeded()
        return try ink(direct)
    }

    private func playedLayer(_ layer: WaveformLayer) throws -> WaveformPlayedLayer {
        try XCTUnwrap(layer.sublayers?.first?.sublayers?.first as? WaveformPlayedLayer)
    }

    private func assertDirectInk(_ layer: WaveformLayer, _ message: String, line: UInt = #line) throws {
        let paths = WaveformLayer.bars(layer.drawing, height: layer.bounds.height, width: layer.bounds.width)
        let played = try playedLayer(layer)
        XCTAssertGreaterThan(layer.playedWidth, 0, message, line: line)
        let playedInk = try ink(played)
        XCTAssertTrue(playedInk.contains { $0 != 0 }, message, line: line)
        XCTAssertEqual(playedInk, try directInk(like: played, [(paths.inside, layer.drawing.played)]), message, line: line)
        let clip = try XCTUnwrap(played.superlayer)
        clip.isHidden = true
        defer { clip.isHidden = false }
        XCTAssertEqual(try ink(layer), try directInk(like: layer, [(paths.outside, layer.drawing.outside), (paths.inside, layer.drawing.unplayed)]), message, line: line)
    }

    func testColoursAloneReuseTheBarMask() throws {
        let (view, layer) = try makeView()
        view.runtime.set("progress", .double(15))
        view.updateNow()
        try assertDirectInk(layer, "first colours")
        let shapes = try XCTUnwrap(layer.shapes)
        let inside = try XCTUnwrap(shapes.inside.mask?.image), outside = try XCTUnwrap(shapes.outside.mask?.image)
        let draws = layer.draws
        for (unplayed, rest, played) in [("#ffffff80", "#20ff4066", "#ff00ffff"), ("#0000ffff", "#ff0000ff", "#00ff0033")] {
            view.runtime.set("unplayed", .string(unplayed))
            view.runtime.set("outside", .string(rest))
            view.runtime.set("played", .string(played))
            view.updateNow()
            try assertDirectInk(layer, unplayed)
            XCTAssertTrue(layer.shapes?.inside.mask?.image === inside)
            XCTAssertTrue(layer.shapes?.outside.mask?.image === outside)
            XCTAssertTrue(try playedLayer(layer).inside === shapes.inside)
        }
        XCTAssertGreaterThan(layer.draws, draws)
    }

    func testGeometryChangesRebuildTheBarMask() throws {
        let (view, layer) = try makeView()
        view.runtime.set("progress", .double(15))
        view.updateNow()
        try assertDirectInk(layer, "start")
        func redraw() throws {
            let played = try playedLayer(layer)
            played.contentsScale = layer.contentsScale
            for layer in [layer, played] {
                layer.setNeedsDisplay()
                layer.displayIfNeeded()
            }
        }
        let parent = try XCTUnwrap(layer.superlayer)
        let changes: [(String, () throws -> Void)] = [
            ("peaks", { view.runtime.set("peaks", .list((0 ..< 10).map { .double($0 % 3 == 0 ? 0.3 : 0.9) })) }),
            ("alignment", { view.runtime.set("alignment", .string("bottom")) }),
            ("bar width", { view.runtime.set("bar", .double(3)) }),
            ("trim", { view.runtime.set("hi", .double(17)) }),
            ("size", { view.runtime.set("wide", .double(23)) }),
            ("scale", {
                layer.contentsScale = 1
                try redraw()
            }),
            ("reset", {
                layer.reset()
                XCTAssertNil(layer.shapes)
                view.runtime.set("progress", .double(16))
            }),
        ]
        for (name, change) in changes {
            let old = try XCTUnwrap(layer.shapes?.inside.mask?.image, name)
            try change()
            view.updateNow()
            try assertDirectInk(layer, name)
            let new = try XCTUnwrap(layer.shapes?.inside.mask?.image, name)
            XCTAssertFalse(new === old, name)
        }
        for _ in 0 ..< 2 {
            parent.isGeometryFlipped.toggle()
            try redraw()
            try assertDirectInk(layer, "orientation")
        }
        layer.removeFromSuperlayer()
        try redraw()
        try assertDirectInk(layer, "detached")
        parent.addSublayer(layer)
    }

    func testMaskMatchesDirectFillInEveryContext() throws {
        var drawing = WaveformLayer.Drawing()
        drawing.peaks = [0.1, 0.35, 1, 0.62, 0.8, 0.47, 0.05, 0.93]
        drawing.trim = 0 ..< .greatestFiniteMagnitude
        let path = WaveformLayer.bars(drawing, height: 20, width: 24).inside
        let shape = WaveformShape(path)
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let extended = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedSRGB))
        let eight = CGImageAlphaInfo.premultipliedLast.rawValue
        let half = eight | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let colors: [CGColor?] = [
            nil,
            CGColor(srgbRed: 0.2, green: 0.55, blue: 0.95, alpha: 1),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.4),
            CGColor(colorSpace: p3, components: [1, 0.1, 0.3, 0.7]),
            CGColor(gray: 0.3, alpha: 0.8),
        ]
        for (space, bits, info) in [(sRGB, 8, eight), (p3, 8, eight), (extended, 16, half)] {
            for scale: CGFloat in [1, 1.5, 2] {
                for flipped in [false, true] {
                    for color in colors {
                        func draw(_ fill: (CGContext) -> Void) throws -> Data {
                            let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(24 * scale), height: Int(20 * scale), bitsPerComponent: bits, bytesPerRow: 0, space: space, bitmapInfo: info))
                            ctx.scaleBy(x: scale, y: scale)
                            if flipped {
                                ctx.translateBy(x: 0, y: 20)
                                ctx.scaleBy(x: 1, y: -1)
                            }
                            fill(ctx)
                            return try XCTUnwrap(ctx.makeImage()?.dataProvider?.data as Data?)
                        }
                        XCTAssertEqual(try draw { shape.fill($0, color) }, try draw { DirectWaveform.fill($0, path, color) }, "\(space) \(scale) \(flipped)")
                    }
                }
            }
        }
    }

    func testAWaveformWithoutFromAndToPlaysAcrossAllBars() throws {
        let (view, layer) = try makeView(range: "")
        view.runtime.set("progress", .double(10))
        view.updateNow()
        XCTAssertEqual(layer.drawing.trim, 0 ..< .greatestFiniteMagnitude)
        XCTAssertEqual(layer.playedWidth, 10)
        XCTAssertEqual(pixel(layer, 7, 10), [0, 255, 0])
        XCTAssertEqual(pixel(layer, 13, 10), [0, 0, 255])
    }

    func testBarsTakeTheirRangeColours() throws {
        let (_, layer) = try makeView()
        XCTAssertEqual(layer.drawing.peaks.count, 10)
        XCTAssertEqual(layer.drawing.trim, 6 ..< 24)
        XCTAssertEqual(pixel(layer, 1, 10), [255, 0, 0])
        XCTAssertEqual(pixel(layer, 7, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 25, 10), [255, 0, 0])
        XCTAssertEqual(pixel(layer, 1, 2), [0, 0, 0])
    }

    func testProgressRedrawsThePlayedPartOnly() throws {
        let (view, layer) = try makeView()
        view.runtime.set("progress", .double(10))
        view.updateNow()
        XCTAssertEqual(layer.drawing.progress, 10)
        XCTAssertEqual(pixel(layer, 7, 10), [0, 255, 0])
        XCTAssertEqual(pixel(layer, 9.5, 10), [0, 255, 0])
        XCTAssertEqual(pixel(layer, 10.5, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 13, 10), [0, 0, 255])
        XCTAssertEqual(pixel(layer, 1, 10), [255, 0, 0])
    }

    func testOnlyChangesInvalidateTheDrawing() throws {
        let (view, layer) = try makeView()
        layer.displayIfNeeded()
        let draws = layer.draws
        let before = layer.drawing
        view.runtime.set("lo", .double(6))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.drawing, before)
        XCTAssertEqual(layer.draws, draws)
        view.runtime.set("progress", .double(15))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.draws, draws, "the playhead only moves the played clip")
        XCTAssertEqual(layer.playedWidth, 9)
        view.runtime.set("hi", .double(12))
        view.updateNow()
        layer.displayIfNeeded()
        XCTAssertEqual(layer.draws, draws + 1)
        XCTAssertEqual(layer.drawing.trim, 6 ..< 12)
        XCTAssertEqual(layer.playedWidth, 6)
    }

    #if DEBUG && os(macOS)
    func testMirrorReusesWaveformPixelsUntilTheBarsChange() throws {
        let (view, layer) = try makeView()
        let mirror = GPUIMirror()
        let sink = GPUIRecordingSink()
        func record() {
            view.updateNow()
            CATransaction.flush()
            _ = mirror.frame(root: layer, size: layer.bounds.size, scale: 2, time: 1, sink: sink)
        }

        view.runtime.set("progress", .double(10))
        record()
        let first = sink.images.map(\.resource)
        let pixels = sink.uploads.map(\.bgra)
        let reads = mirror.resources.work.readbacks.count
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(sink.uploads.map(\.resource), first)
        XCTAssertEqual(reads, 2)
        let before = sink.items
        view.runtime.set("progress", .double(15))
        record()
        XCTAssertEqual(layer.playedWidth, 9)
        XCTAssertNotEqual(sink.items, before)
        XCTAssertEqual(sink.images.map(\.resource), first)
        XCTAssertTrue(sink.uploads.isEmpty)
        XCTAssertEqual(mirror.resources.work.readbacks.count, reads)

        view.runtime.set("peaks", .list(Array(repeating: .double(0.25), count: 10)))
        record()
        XCTAssertEqual(sink.uploads.count, 2)
        XCTAssertEqual(sink.uploads.map(\.resource), sink.images.map(\.resource))
        for (old, new) in zip(pixels, sink.uploads) {
            XCTAssertNotEqual(new.bgra, old)
        }
        let updated = mirror.resources.work.readbacks.count
        record()
        XCTAssertEqual(mirror.resources.work.readbacks.count, updated)

        view.runtime.set("peaks", .list([]))
        record()
        XCTAssertEqual(sink.uploads.count, 2)
        for upload in sink.uploads {
            XCTAssertTrue(upload.bgra.allSatisfy { $0 == 0 })
        }
    }
    #endif

    func testPeaksAndBarsSurviveTheBinaryRoundTrip() throws {
        let decoded = try Document(data: try LoomCompiler.compile("Waveform([0.5, 1], bars: [\"width\": 3]).frame(width: 10, height: 10)").encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.kind == .waveform && $0.prop(.peaks) != nil && $0.prop(.bars) != nil })
    }
}
