#if DEBUG && os(macOS)
import AppKit
import XCTest
@testable import LoomUI

final class GPUIMirrorIncrementalTests: XCTestCase {
    private let red: UInt32 = 0xFF0000FF
    private let green: UInt32 = 0x00FF00FF
    private let blue: UInt32 = 0x0000FFFF
    private var root = CALayer()
    private var mirror = GPUIMirror()
    private var sink = GPUIRecordingSink()

    override func setUp() {
        root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(x: 0, y: 0, width: 240, height: 180)
        root.masksToBounds = true
        mirror = GPUIMirror()
        mirror.hook = nil
        sink = GPUIRecordingSink()
    }

    private func color(_ value: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(value >> 24) / 255, green: CGFloat(value >> 16 & 0xFF) / 255, blue: CGFloat(value >> 8 & 0xFF) / 255, alpha: CGFloat(value & 0xFF) / 255)
    }

    @discardableResult
    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ fill: UInt32 = 0, in parent: CALayer? = nil) -> CALayer {
        let layer = CALayer()
        layer.delegate = LoomActionlessDelegate.shared
        layer.frame = CGRect(x: x, y: y, width: width, height: height)
        if fill != 0 { layer.backgroundColor = color(fill) }
        (parent ?? root).addSublayer(layer)
        return layer
    }

    private func image(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    @discardableResult
    private func record(time: Double = 1) -> (natives: [CGRect], animates: Bool) {
        mirror.frame(root: root, size: root.bounds.size, scale: 2, time: time, sink: sink)
    }

    private func assertMatchesFullWalk(file: StaticString = #filePath, line: UInt = #line) {
        mirror.incremental = true
        record()
        record()
        let incrementalItems = sink.items
        let incrementalQuads = sink.quads
        let incrementalImages = sink.images
        let incrementalUploads = sink.uploads
        mirror.incremental = false
        record()
        XCTAssertEqual(sink.items, incrementalItems, file: file, line: line)
        XCTAssertEqual(sink.quads, incrementalQuads, file: file, line: line)
        XCTAssertEqual(sink.images, incrementalImages, file: file, line: line)
        XCTAssertEqual(sink.uploads.map(\.resource), incrementalUploads.map(\.resource), file: file, line: line)
        mirror.incremental = true
        let incrementalFrame = mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1)
        mirror.incremental = false
        let fullFrame = mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1)
        XCTAssertEqual(incrementalFrame.data.dropFirst(32), fullFrame.data.dropFirst(32), file: file, line: line)
        XCTAssertEqual(incrementalFrame.natives, fullFrame.natives, file: file, line: line)
        XCTAssertEqual(incrementalFrame.animates, fullFrame.animates, file: file, line: line)
        mirror.incremental = true
    }

    func testUnchangedFrameMatchesFullWalkAndReusesTheTree() {
        box(10, 10, 40, 40, red)
        box(60, 20, 50, 30, green)
        record()
        let first = sink.items
        record()
        XCTAssertEqual(sink.items, first)
        XCTAssertGreaterThan(mirror.statistics.reused, 0)
        assertMatchesFullWalk()
    }

    func testGeometryChangeMatchesFullWalk() {
        let layer = box(10, 10, 40, 40, red)
        record()
        layer.frame = CGRect(x: 30, y: 24, width: 40, height: 40)
        record()
        XCTAssertEqual(sink.quads.first?.rect, CGRect(x: 30, y: 24, width: 40, height: 40))
        assertMatchesFullWalk()
    }

    func testScrollTranslationMatchesFullWalk() {
        let content = box(0, 0, 240, 400)
        for index in 0..<12 {
            box(8, CGFloat(index) * 36, 220, 32, index.isMultiple(of: 2) ? red : green, in: content)
        }
        record()
        content.position = CGPoint(x: content.position.x, y: content.position.y - 48)
        record()
        XCTAssertGreaterThan(mirror.statistics.reused, 0)
        assertMatchesFullWalk()
        content.position = CGPoint(x: content.position.x, y: content.position.y - 80)
        record()
        assertMatchesFullWalk()
    }

    func testOpacityAndVisibilityMatchFullWalk() {
        let layer = box(10, 10, 40, 40, red)
        let hidden = box(60, 10, 40, 40, green)
        record()
        layer.opacity = 0.5
        hidden.isHidden = true
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [GPUIColor.faded(red, 0.5)])
        assertMatchesFullWalk()
        hidden.isHidden = false
        hidden.opacity = 0
        record()
        assertMatchesFullWalk()
    }

    func testStyleGradientAndImageChangesMatchFullWalk() throws {
        let layer = box(10, 10, 80, 40, red)
        layer.cornerRadius = 6
        let gradient = CAGradientLayer()
        gradient.delegate = LoomActionlessDelegate.shared
        gradient.frame = CGRect(x: 100, y: 10, width: 80, height: 40)
        gradient.colors = [color(red), color(blue)]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        root.addSublayer(gradient)
        let picture = box(10, 70, 40, 40)
        picture.contents = try image(8, 8)
        picture.contentsScale = 1
        record()
        layer.backgroundColor = color(green)
        layer.borderWidth = 2
        layer.borderColor = color(blue)
        gradient.colors = [color(green), color(red)]
        picture.contents = try image(10, 10)
        record()
        XCTAssertEqual(sink.quads.first?.fill, green)
        assertMatchesFullWalk()
    }

    func testChildAddRemoveAndReorderMatchFullWalk() {
        let first = box(0, 0, 40, 40, red)
        let second = box(20, 20, 40, 40, green)
        record()
        first.zPosition = 2
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [green, red])
        assertMatchesFullWalk()
        second.removeFromSuperlayer()
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red])
        assertMatchesFullWalk()
        box(8, 8, 20, 20, blue)
        record()
        XCTAssertEqual(Set(sink.quads.map(\.fill)), [red, blue])
        assertMatchesFullWalk()
        root.insertSublayer(second, at: 0)
        second.zPosition = 0
        first.zPosition = 0
        record()
        assertMatchesFullWalk()
    }

    func testEncodedBytesStayIdenticalAcrossNoOpFrames() {
        box(12, 16, 48, 32, red)
        let first = mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1).data
        let second = mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1).data
        XCTAssertEqual(first.dropFirst(32), second.dropFirst(32))
        XCTAssertNotEqual(first, second)
        XCTAssertGreaterThan(mirror.statistics.reused, 0)
    }

    func testMediaGridScaleMirrorBenchmark() throws {
        let content = box(0, 0, 240, 2400)
        for row in 0..<40 {
            for column in 0..<10 {
                let tile = box(CGFloat(column) * 24, CGFloat(row) * 24, 22, 22, (row + column).isMultiple(of: 2) ? red : blue, in: content)
                tile.contents = try image(8, 8)
                tile.contentsScale = 1
            }
        }
        func measure(incremental: Bool) -> (p50: Double, p99: Double, reused: Int) {
            let target = GPUIMirror()
            target.hook = nil
            target.incremental = incremental
            var samples: [Double] = []
            var reused = 0
            for frame in 0..<240 {
                content.position = CGPoint(x: 120, y: 1200 - CGFloat(frame) * 6)
                let started = CACurrentMediaTime()
                target.frame(root: root, size: root.bounds.size, scale: 2, time: Double(frame) / 120, sink: sink)
                samples.append((CACurrentMediaTime() - started) * 1000)
                reused += target.statistics.reused
            }
            let ordered = samples.sorted()
            return (ordered[ordered.count / 2], ordered[Int(Double(ordered.count - 1) * 0.99)], reused)
        }
        let before = measure(incremental: false)
        let after = measure(incremental: true)
        print("GPUI mirror media-grid-scale 240 frames full p50 \(before.p50) p99 \(before.p99) incremental p50 \(after.p50) p99 \(after.p99) reused \(after.reused)")
        XCTAssertGreaterThan(after.reused, 0)
        XCTAssertLessThanOrEqual(after.p99, before.p99 * 1.25 + 1)
    }
}
#endif
