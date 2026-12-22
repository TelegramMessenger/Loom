#if DEBUG && os(macOS)
import AppKit
import XCTest
@testable import LoomUI

final class GPUIMirrorOcclusionTests: XCTestCase {
    private let red: UInt32 = 0xFF0000FF
    private let green: UInt32 = 0x00FF00FF
    private let blue: UInt32 = 0x0000FFFF
    private var root = CALayer()
    private var mirror = GPUIMirror()
    private var sink = GPUIRecordingSink()

    override func setUp() {
        root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 160)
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

    @discardableResult
    private func record() -> (natives: [CGRect], animates: Bool) {
        mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1, sink: sink)
    }

    func testOpaqueSiblingSkipsAFullyCoveredSubtree() {
        let list = box(10, 10, 80, 80)
        for row in 0 ..< 8 { box(0, CGFloat(row) * 10, 80, 10, red, in: list) }
        box(0, 0, 200, 160, green)
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [green])
        XCTAssertGreaterThan(mirror.statistics.skipped, 0)
        XCTAssertLessThan(mirror.statistics.visited, 6)
    }

    func testTranslucentScrimKeepsTheCoveredList() {
        box(10, 10, 80, 80, red)
        box(0, 0, 200, 160, 0x00000066)
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red, 0x00000066])
        XCTAssertEqual(mirror.statistics.skipped, 0)
    }

    func testPartialCoverKeepsTheUncoveredSibling() {
        box(10, 10, 80, 40, red)
        box(10, 40, 80, 40, green)
        box(0, 50, 200, 110, blue)
        record()
        XCTAssertTrue(sink.quads.map(\.fill).contains(red))
        XCTAssertTrue(sink.quads.map(\.fill).contains(green))
        XCTAssertTrue(sink.quads.map(\.fill).contains(blue))
    }

    func testRoundedCornerGapsStayVisible() {
        box(4, 4, 16, 16, red)
        box(40, 40, 20, 20, green)
        let sheet = box(0, 0, 200, 160, blue)
        sheet.cornerRadius = 24
        record()
        XCTAssertTrue(sink.quads.map(\.fill).contains(red))
        XCTAssertFalse(sink.quads.map(\.fill).contains(green))
        XCTAssertTrue(sink.quads.map(\.fill).contains(blue))
    }

    func testBackdropBlurDoesNotOcclude() throws {
        box(10, 10, 80, 80, red)
        let bar = box(0, 0, 200, 160, 0xFFFFFF80)
        bar.backgroundFilters = [try XCTUnwrap(CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 5]))]
        record()
        XCTAssertTrue(sink.quads.map(\.fill).contains(red))
    }

    func testBlendModeDoesNotOcclude() {
        box(10, 10, 80, 80, red)
        let cover = box(0, 0, 200, 160, green)
        cover.compositingFilter = "softLightBlendMode"
        record()
        XCTAssertTrue(sink.quads.map(\.fill).contains(red))
    }

    func testShadowOutsideTheCoverKeepsTheLayer() {
        let card = box(20, 20, 40, 40, red)
        card.shadowOpacity = 1
        card.shadowRadius = 12
        card.shadowOffset = CGSize(width: 0, height: 30)
        card.shadowColor = color(0x000000FF)
        box(0, 0, 80, 80, green)
        record()
        XCTAssertTrue(sink.quads.contains { $0.fill == red || $0.shadow.color != 0 })
    }

    func testShadowInsideTheCoverCanSkip() {
        let card = box(40, 40, 20, 20, red)
        card.shadowOpacity = 1
        card.shadowRadius = 2
        card.shadowOffset = .zero
        card.shadowColor = color(0x000000FF)
        box(0, 0, 200, 160, green)
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [green])
        XCTAssertGreaterThan(mirror.statistics.skipped, 0)
    }

    func testUncoveringRestoresTheSkippedSubtree() {
        let list = box(10, 10, 80, 80, red)
        box(0, 0, 20, 20, green, in: list)
        let sheet = box(0, 0, 200, 160, blue)
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [blue])
        sheet.removeFromSuperlayer()
        record()
        XCTAssertTrue(sink.quads.map(\.fill).contains(red))
        XCTAssertTrue(sink.quads.map(\.fill).contains(green))
    }

    func testCoveredRowsSkipWhileAPartialRowStays() {
        let list = box(0, 0, 200, 160)
        for row in 0 ..< 10 { box(8, CGFloat(row) * 16, 184, 16, red, in: list) }
        box(0, 48, 200, 112, blue)
        record()
        let reds = sink.quads.filter { $0.fill == red }
        XCTAssertGreaterThan(reds.count, 0)
        XCTAssertLessThan(reds.count, 6)
        XCTAssertGreaterThan(mirror.statistics.skipped, 5)
        XCTAssertTrue(sink.quads.map(\.fill).contains(blue))
    }

    func testShapeLayerDoesNotOcclude() {
        box(10, 10, 80, 80, red)
        let shape = CAShapeLayer()
        shape.delegate = LoomActionlessDelegate.shared
        shape.frame = CGRect(x: 0, y: 0, width: 200, height: 160)
        shape.fillColor = color(green)
        shape.path = CGPath(ellipseIn: CGRect(x: 20, y: 20, width: 40, height: 40), transform: nil)
        shape.backgroundColor = color(green)
        root.addSublayer(shape)
        record()
        XCTAssertTrue(sink.quads.map(\.fill).contains(red))
        XCTAssertEqual(mirror.statistics.skipped, 0)
    }

    func testClippedOpaqueChildDoesNotCoverOutsideItsParent() {
        box(10, 120, 80, 30, red)
        let clip = box(0, 0, 200, 100)
        clip.masksToBounds = true
        box(0, 0, 200, 160, green, in: clip)
        record()
        XCTAssertTrue(sink.quads.map(\.fill).contains(red))
        XCTAssertTrue(sink.quads.map(\.fill).contains(green))
    }

    func testAnimatedCoverUsesCurrentGeometry() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        descriptor.usage = [.renderTarget]
        let renderer = CARenderer(mtlTexture: try XCTUnwrap(device.makeTexture(descriptor: descriptor)))
        renderer.layer = root
        defer { renderer.layer = nil }
        box(20, 20, 40, 40, red)
        let sheet = box(0, 200, 200, 160, blue)
        let slide = CABasicAnimation(keyPath: "position")
        slide.fromValue = CGPoint(x: 100, y: 280)
        slide.toValue = CGPoint(x: 100, y: 80)
        slide.duration = 1
        slide.fillMode = .forwards
        slide.isRemovedOnCompletion = false
        sheet.add(slide, forKey: "slide")
        CATransaction.flush()
        mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 0, sink: sink)
        XCTAssertTrue(sink.quads.map(\.fill).contains(red))
        mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1, sink: sink)
        XCTAssertFalse(sink.quads.map(\.fill).contains(red))
        XCTAssertTrue(sink.quads.map(\.fill).contains(blue))
    }
}

final class GPUIMirrorOcclusionPixelTests: GPUIPixelTestCase {
    func testOpaqueSheetKeepsVisibleMarginsAndCornerGaps() throws {
        let root = makeRoot()
        for row in 0 ..< 8 { box(CGRect(x: 8, y: CGFloat(row) * 14, width: 144, height: 12), color(0.8, 0.2, 0.2), in: root) }
        box(CGRect(x: 0, y: 0, width: 160, height: 120), color(0, 0, 0, 0.4), in: root)
        let sheet = box(CGRect(x: 0, y: 36, width: 160, height: 84), color(0.95, 0.95, 0.97), in: root)
        sheet.cornerRadius = 18
        sheet.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheet.masksToBounds = true
        sheet.shadowOpacity = 0.3
        sheet.shadowRadius = 8
        sheet.shadowOffset = CGSize(width: 0, height: -4)
        try compare(root, "occlusion-sheet", allowed: 0.02)
    }

    func testTranslucentScrimAndPartialCoverMatchCoreAnimation() throws {
        let root = makeRoot()
        box(CGRect(x: 10, y: 10, width: 70, height: 70), color(0.2, 0.4, 0.9), in: root)
        box(CGRect(x: 40, y: 40, width: 70, height: 70), color(0.9, 0.5, 0.1, 0.7), in: root)
        try compare(root, "occlusion-partial", allowed: 0.02)
    }
}
#endif
