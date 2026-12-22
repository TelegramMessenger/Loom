#if DEBUG && os(macOS)
import AppKit
import AVFoundation
import XCTest
@testable import LoomCore
@testable import LoomUI

final class GPUIRecordingSink: GPUIDisplaySink {
    var items: [GPUIItem] = []
    var uploads: [GPUIImageUpload] = []
    var released: [GPUIResource] = []
    var paths: [GPUIResource: [GPUIPathCommand]] = [:]
    var releasedPaths: [GPUIResource] = []
    var ended = 0

    func begin(sequence: UInt64, time: Double) {
        items = []
        uploads = []
        released = []
        releasedPaths = []
    }

    func register(_ image: GPUIImageUpload) { uploads.append(image) }
    func register(path: GPUIResource, commands: [GPUIPathCommand]) { paths[path] = commands }
    func draw(_ item: GPUIItem) { items.append(item) }
    func release(image: GPUIResource) { released.append(image) }
    func release(path: GPUIResource) { releasedPaths.append(path) }
    func end() { ended += 1 }

    var quads: [GPUIQuad] { items.compactMap { if case let .quad(quad) = $0 { return quad } else { return nil } } }
    var images: [GPUIImage] { items.compactMap { if case let .image(image) = $0 { return image } else { return nil } } }
}

final class GPUIMirrorTests: XCTestCase {
    private let red: UInt32 = 0xFF0000FF
    private let green: UInt32 = 0x00FF00FF
    private let blue: UInt32 = 0x0000FFFF
    private var root = CALayer()
    private var mirror = GPUIMirror()
    private var sink = GPUIRecordingSink()

    override func setUp() {
        root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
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

    private func image(_ width: Int, _ height: Int, alpha: CGFloat = 1) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: alpha))
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
        return try XCTUnwrap(context.makeImage())
    }

    @discardableResult
    private func record() -> (natives: [CGRect], animates: Bool) {
        mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1, sink: sink)
    }

    private func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }

    func testOverlappingSiblingsKeepOrderAndZPosition() {
        let first = box(0, 0, 50, 50, red)
        box(10, 10, 50, 50, green)
        box(20, 20, 50, 50, blue)
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red, green, blue])
        first.zPosition = 1
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [green, blue, red])
        first.zPosition = -1
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red, green, blue])
        XCTAssertEqual(sink.quads.map(\.rect), [rect(0, 0, 50, 50), rect(10, 10, 50, 50), rect(20, 20, 50, 50)])
    }

    func testNestedClipsAndCulling() {
        let outer = box(10, 10, 100, 60)
        outer.masksToBounds = true
        outer.cornerRadius = 8
        let inner = box(50, 0, 100, 100, in: outer)
        inner.masksToBounds = true
        box(0, 0, 20, 20, red, in: inner)
        box(60, 0, 20, 20, green, in: inner)
        record()
        XCTAssertEqual(sink.items, [
            .pushClip(rect(10, 10, 100, 60), .init(topLeft: 8, topRight: 8, bottomRight: 8, bottomLeft: 8)),
            .pushClip(rect(60, 10, 100, 100), .zero),
            .quad(.init(rect: rect(60, 10, 20, 20), fill: red)),
            .popClip, .popClip,
        ])
        XCTAssertEqual(mirror.statistics.skipped, 1)
    }

    func testClipThatCoversTheVisibleAreaIsElided() {
        let outer = box(-10, -10, 400, 400)
        outer.masksToBounds = true
        box(10, 10, 20, 20, red, in: outer)
        record()
        XCTAssertEqual(sink.items, [.quad(.init(rect: rect(0, 0, 20, 20), fill: red))])
    }

    func testOverflowOfAnOffscreenParentIsDrawn() {
        let parent = box(-100, 0, 50, 50, blue)
        box(120, 0, 20, 20, red, in: parent)
        record()
        XCTAssertEqual(sink.items, [.quad(.init(rect: rect(20, 0, 20, 20), fill: red))])
        parent.masksToBounds = true
        record()
        XCTAssertEqual(sink.items, [])
    }

    func testContentsOverflowingAnOffscreenLayerAreDrawn() throws {
        let layer = box(-50, 0, 40, 40)
        layer.contents = try image(80, 40)
        layer.contentsScale = 1
        layer.contentsGravity = .center
        record()
        XCTAssertEqual(sink.images.map(\.rect), [rect(-70, 0, 80, 40)])
        layer.masksToBounds = true
        record()
        XCTAssertEqual(sink.items, [])
    }

    func testHiddenAndTransparentSubtrees() {
        let hidden = box(0, 0, 50, 50, red)
        box(0, 0, 10, 10, green, in: hidden)
        let clear = box(0, 0, 50, 50, red)
        box(0, 0, 10, 10, green, in: clear)
        hidden.isHidden = true
        clear.opacity = 0
        record()
        XCTAssertEqual(sink.items, [])
        root.isHidden = true
        root.opacity = 0
        hidden.isHidden = false
        record()
        XCTAssertEqual(sink.quads.map(\.fill), [red, green])
    }

    func testOpacityFoldsLeavesAndGroupsOverlaps() {
        let leaf = box(0, 0, 10, 10, red)
        leaf.opacity = 0.5
        let group = box(20, 0, 20, 20, red)
        group.opacity = 0.25
        box(0, 0, 10, 10, green, in: group)
        record()
        XCTAssertEqual(sink.items, [
            .quad(.init(rect: rect(0, 0, 10, 10), fill: 0xFF000080)),
            .pushOpacity(0.25),
            .quad(.init(rect: rect(20, 0, 20, 20), fill: red)),
            .quad(.init(rect: rect(20, 0, 10, 10), fill: green)),
            .popOpacity,
        ])
    }

    func testRotationPushesACenteredTransform() throws {
        let layer = box(40, 20, 40, 20, red)
        layer.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1)
        box(0, 0, 10, 5, green, in: layer)
        record()
        guard case let .pushTransform(transform)? = sink.items.first else { return XCTFail("\(sink.items)") }
        XCTAssertEqual(sink.items.count, 4)
        XCTAssertEqual(sink.items.last, .popTransform)
        XCTAssertEqual(sink.quads.map(\.rect), [rect(0, 0, 40, 20), rect(0, 0, 10, 5)])
        let corner = CGPoint.zero.applying(transform), expected = layer.convert(CGPoint.zero, to: root)
        XCTAssertEqual(corner.x, expected.x, accuracy: 1e-6)
        XCTAssertEqual(corner.y, expected.y, accuracy: 1e-6)
        XCTAssertEqual(transform.b, 1, accuracy: 1e-6)
    }

    func testScaleIsAppliedWithoutATransform() {
        let layer = box(40, 20, 40, 20, red)
        layer.cornerRadius = 4
        layer.borderWidth = 1
        layer.borderColor = color(blue)
        layer.transform = CATransform3DMakeScale(0.5, 0.5, 1)
        record()
        XCTAssertEqual(sink.items, [.quad(.init(rect: rect(50, 25, 20, 10), radii: .init(topLeft: 2, topRight: 2, bottomRight: 2, bottomLeft: 2),
                                                fill: red, borderWidth: 0.5, border: blue))])
        layer.transform = CATransform3DMakeScale(0.5, 1, 1)
        record()
        XCTAssertEqual(sink.items.count, 3)
    }

    func testRoundedCornersFollowTheFlip() {
        let layer = box(0, 0, 40, 40, red)
        layer.cornerRadius = 100
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMaxYCorner]
        record()
        XCTAssertEqual(sink.quads.first?.radii, .init(topLeft: 20, topRight: 0, bottomRight: 20, bottomLeft: 0))
        root.isGeometryFlipped = false
        record()
        XCTAssertEqual(sink.quads.first?.radii, .init(topLeft: 0, topRight: 20, bottomRight: 0, bottomLeft: 20))
        XCTAssertEqual(sink.quads.first?.rect, rect(0, 60, 40, 40))
    }

    func testBorderIsDrawnAboveSublayers() {
        let layer = box(0, 0, 40, 40, red)
        layer.borderWidth = 2
        layer.borderColor = color(blue)
        record()
        XCTAssertEqual(sink.quads, [.init(rect: rect(0, 0, 40, 40), fill: red, borderWidth: 2, border: blue)])
        box(0, 0, 40, 40, green, in: layer)
        record()
        XCTAssertEqual(sink.quads, [
            .init(rect: rect(0, 0, 40, 40), fill: red), .init(rect: rect(0, 0, 40, 40), fill: green),
            .init(rect: rect(0, 0, 40, 40), borderWidth: 2, border: blue),
        ])
    }

    func testShadow() {
        let layer = box(10, 10, 40, 40, red)
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 1, height: 2)
        layer.shadowColor = color(0x000000FF)
        record()
        XCTAssertEqual(sink.quads.map(\.shadow), [.init(x: 1, y: 2, blur: 3, color: 0x80)])
        root.isGeometryFlipped = false
        record()
        XCTAssertEqual(sink.quads.map(\.shadow), [.init(x: 1, y: -2, blur: 3, color: 0x80)])
        root.isGeometryFlipped = true
        layer.shadowPath = CGPath(rect: CGRect(x: 0, y: 0, width: 40, height: 10), transform: nil)
        record()
        XCTAssertEqual(sink.quads.map(\.rect), [rect(10, 10, 40, 10), rect(10, 10, 40, 40)])
        layer.shadowPath = nil
        layer.masksToBounds = true
        record()
        XCTAssertEqual(sink.quads.map(\.shadow), [.init()])
    }

    func testContentsGravity() throws {
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(20, 10)
        layer.contentsScale = 1
        func target(_ gravity: CALayerContentsGravity) -> CGRect? {
            layer.contentsGravity = gravity
            record()
            return sink.images.first?.rect
        }
        XCTAssertEqual(target(.resize), rect(0, 0, 40, 40))
        XCTAssertEqual(target(.resizeAspect), rect(0, 10, 40, 20))
        XCTAssertEqual(target(.resizeAspectFill), rect(-20, 0, 80, 40))
        XCTAssertEqual(target(.center), rect(10, 15, 20, 10))
        XCTAssertEqual(target(.top), rect(10, 30, 20, 10))
        XCTAssertEqual(target(.bottom), rect(10, 0, 20, 10))
        XCTAssertEqual(target(.left), rect(0, 15, 20, 10))
        XCTAssertEqual(target(.right), rect(20, 15, 20, 10))
        XCTAssertEqual(target(.topLeft), rect(0, 30, 20, 10))
        XCTAssertEqual(target(.bottomLeft), rect(0, 0, 20, 10))
        XCTAssertEqual(target(.bottomRight), rect(20, 0, 20, 10))
        XCTAssertEqual(target(CALayerContentsGravity(rawValue: "unknown")), rect(10, 15, 20, 10))
        XCTAssertEqual(target(.topRight), rect(20, 30, 20, 10))
        root.isGeometryFlipped = false
        XCTAssertEqual(target(.top), rect(10, 60, 20, 10))
        root.isGeometryFlipped = true
        layer.contentsScale = 2
        XCTAssertEqual(target(.center), rect(15, 17.5, 10, 5))
    }

    func testMaskedAspectFillIsCroppedWithRadii() throws {
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(20, 10)
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.cornerRadius = 20
        record()
        XCTAssertEqual(sink.items.count, 1)
        XCTAssertEqual(sink.images.first?.rect, rect(0, 0, 40, 40))
        XCTAssertEqual(sink.images.first?.source, rect(0.25, 0, 0.5, 1))
        XCTAssertEqual(sink.images.first?.radii.topLeft, 20)
        layer.contentsGravity = .resizeAspect
        record()
        XCTAssertEqual(sink.items.count, 3)
        XCTAssertEqual(sink.images.first?.rect, rect(0, 10, 40, 20))
    }

    func testContentsRectFollowsTheFlip() throws {
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(20, 20)
        layer.contentsRect = rect(0, 0, 1, 0.25)
        record()
        XCTAssertEqual(sink.images.first?.source, rect(0, 0, 1, 0.25))
        root.isGeometryFlipped = false
        record()
        XCTAssertEqual(sink.images.first?.source, rect(0, 0.75, 1, 0.25))
    }

    func testStretchableContentsBecomeSlices() throws {
        let layer = box(10, 10, 60, 40)
        layer.contents = try image(20, 20)
        layer.contentsScale = 2
        layer.contentsCenter = rect(0.4, 0.4, 0.2, 0.2)
        layer.opacity = 0.5
        record()
        XCTAssertEqual(sink.images.count, 9)
        XCTAssertEqual(sink.items.count, 9)
        XCTAssertEqual(sink.images.first?.rect, rect(10, 10, 4, 4))
        XCTAssertEqual(sink.images.last?.rect, rect(66, 46, 4, 4))
        XCTAssertEqual(sink.images.reduce(0) { $0 + $1.rect.width * $1.rect.height }, 2400)
        XCTAssertEqual(Set(sink.images.map(\.opacity)), [0.5])
    }

    func testBackdropLevelDoesNotRetainSourceImage() throws {
        let resources = GPUIMirrorResources()
        weak var source: CGImage?
        try autoreleasepool {
            let backdrop = try image(64, 64)
            source = backdrop
            XCTAssertEqual(resources.level(backdrop), 1.0 / 3.0, accuracy: 0.01)
            XCTAssertEqual(resources.level(backdrop), 1.0 / 3.0, accuracy: 0.01)
        }
        withExtendedLifetime(resources) { XCTAssertNil(source) }
    }

    func testImagesUploadOnceAndReleaseAfterTwoFrames() throws {
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(4, 4)
        record()
        XCTAssertEqual(sink.uploads.count, 1)
        let first = try XCTUnwrap(sink.uploads.first)
        XCTAssertEqual([first.width, first.height, first.bytesPerRow, first.bgra.count], [4, 4, 16, 64])
        XCTAssertEqual(Array(first.bgra.prefix(4)), [0, 0, 255, 255])
        XCTAssertEqual(Array(first.bgra.suffix(4)), [0, 0, 0, 0])
        XCTAssertFalse(record().animates)
        XCTAssertEqual(sink.uploads.count, 0)
        XCTAssertEqual(sink.images.map(\.resource), [first.resource])
        layer.contents = try image(4, 4, alpha: 0.5)
        XCTAssertTrue(record().animates)
        let second = try XCTUnwrap(sink.uploads.first)
        XCTAssertNotEqual(second.resource, first.resource)
        XCTAssertEqual(Array(second.bgra.prefix(4)), [0, 0, 128, 128])
        XCTAssertEqual(sink.released, [])
        XCTAssertFalse(record().animates)
        XCTAssertEqual(sink.released, [first.resource])
        record()
        XCTAssertEqual(sink.released, [])
        XCTAssertEqual(mirror.resources.imageCount, 1)
        mirror.reset()
        record()
        XCTAssertEqual(sink.uploads.count, 1)
    }

    func testStoredPixelsMatchDrawnPixels() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 64,
                                              space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra))
        for x in 0 ..< 16 {
            for y in 0 ..< 8 {
                context.setFillColor(CGColor(srgbRed: CGFloat(x) / 16, green: CGFloat(y) / 8, blue: 0.25, alpha: x % 3 == 0 ? 0.5 : 1))
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        let whole = try XCTUnwrap(context.makeImage())
        let display = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let sources = [whole, try XCTUnwrap(whole.copy(colorSpace: display))] + (try [
            CGRect(x: 5, y: 2, width: 8, height: 4), CGRect(x: 5, y: 0, width: 8, height: 8), CGRect(x: 0, y: 3, width: 16, height: 5),
            CGRect(x: 0, y: 0, width: 16, height: 3), CGRect(x: 0, y: 0, width: 8, height: 8)
        ].map { try XCTUnwrap(whole.cropping(to: $0)) })
        let layer = box(0, 0, 40, 40)
        for source in sources {
            layer.contents = source
            record()
            let upload = try XCTUnwrap(sink.uploads.first)
            XCTAssertEqual([upload.width, upload.height], [source.width, source.height])
            XCTAssertEqual(upload.bgra.count, upload.bytesPerRow * upload.height)
            let drawn = try XCTUnwrap(CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: source.width * 4,
                                                space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra))
            drawn.interpolationQuality = .none
            drawn.setBlendMode(.copy)
            drawn.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            let expected = [UInt8](try XCTUnwrap(drawn.makeImage()?.dataProvider?.data as Data?))
            let pixels = [UInt8](upload.bgra)
            let rows = (0 ..< upload.height).flatMap { pixels[($0 * upload.bytesPerRow) ..< ($0 * upload.bytesPerRow + upload.width * 4)] }
            XCTAssertEqual(rows, expected)
        }
    }

    func testLargeImagesConvertOffTheMainThread() throws {
        mirror.resources.asynchronousPixels = 100
        box(0, 0, 40, 40).contents = try image(20, 20)
        XCTAssertTrue(record().animates)
        XCTAssertEqual(sink.items, [])
        let deadline = Date(timeIntervalSinceNow: 5)
        while sink.uploads.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            record()
        }
        XCTAssertEqual(sink.uploads.count, 1)
        XCTAssertEqual(sink.images.count, 1)
        XCTAssertFalse(record().animates)
    }

    func testALayerKeepsItsImageWhileALargeReplacementConverts() throws {
        mirror.resources.asynchronousPixels = 100
        let layer = box(0, 0, 40, 40)
        layer.contents = try image(10, 10)
        record()
        let first = try XCTUnwrap(sink.images.first?.resource)
        layer.contents = try image(20, 20)
        record()
        XCTAssertEqual(sink.images.map(\.resource), [first])
        layer.contents = try image(30, 30)
        record()
        record()
        XCTAssertEqual(sink.images.map(\.resource), [first])
        let deadline = Date(timeIntervalSinceNow: 5)
        while sink.uploads.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            record()
        }
        XCTAssertEqual(sink.uploads.map(\.width), [20])
        XCTAssertEqual(sink.images.map(\.resource), sink.uploads.map(\.resource))
        layer.contents = try image(5, 5)
        record()
        XCTAssertEqual(sink.uploads.map(\.width), [5])
        XCTAssertEqual(sink.images.map(\.resource), sink.uploads.map(\.resource))
    }

    func testDrawnLayersAreRasterizedAndRefreshed() throws {
        final class Drawn: CALayer {
            var fill = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
            override func draw(in context: CGContext) {
                context.setFillColor(fill)
                context.fill(bounds)
            }
        }
        let layer = Drawn()
        layer.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        layer.contentsScale = 2
        root.addSublayer(layer)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        record()
        let upload = try XCTUnwrap(sink.uploads.first)
        XCTAssertEqual([upload.width, upload.height], [20, 20])
        XCTAssertEqual(Array(upload.bgra.prefix(4)), [0, 0, 255, 255])
        record()
        XCTAssertEqual(sink.uploads.count, 0)
        layer.fill = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        record()
        XCTAssertEqual(sink.uploads.first.map { Array($0.bgra.prefix(4)) }, [255, 0, 0, 255])
    }

    func testMaskRecordsAndPlainMaskClip() throws {
        let layer = box(0, 0, 40, 40, red)
        let mask = CALayer()
        mask.frame = CGRect(x: 5, y: 5, width: 20, height: 20)
        mask.cornerRadius = 5
        mask.backgroundColor = color(0x000000FF)
        layer.mask = mask
        record()
        XCTAssertEqual(sink.items, [
            .pushClip(rect(5, 5, 20, 20), .init(topLeft: 5, topRight: 5, bottomRight: 5, bottomLeft: 5)),
            .quad(.init(rect: rect(0, 0, 40, 40), fill: red)), .popClip,
        ])
        mask.contents = try image(20, 20)
        record()
        XCTAssertEqual(sink.items.count, 6)
        XCTAssertEqual(sink.items.first, .beginMask)
        XCTAssertEqual(sink.items[3], .maskContent)
        XCTAssertEqual(sink.items.last, .endMask)
        layer.mask = CAShapeLayer()
        record()
        XCTAssertEqual(sink.items, [.quad(.init(rect: rect(0, 0, 40, 40), fill: red))])
        XCTAssertEqual(mirror.statistics.unsupported, 1)
    }

    func testNativeLayersAreReportedInRootCoordinates() {
        root.isGeometryFlipped = false
        let clip = box(10, 10, 50, 50)
        clip.masksToBounds = true
        let metal = CAMetalLayer()
        metal.frame = CGRect(x: 20, y: 20, width: 100, height: 100)
        clip.addSublayer(metal)
        let video = AVPlayerLayer()
        video.frame = CGRect(x: 100, y: 0, width: 20, height: 20)
        video.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1)
        root.addSublayer(video)
        let natives = record().natives
        XCTAssertEqual(sink.items, [])
        XCTAssertEqual(natives.count, 2)
        XCTAssertEqual(natives.first, rect(30, 30, 30, 30))
        XCTAssertEqual(natives.last?.minX ?? 0, 100, accuracy: 1e-6)
        XCTAssertEqual(natives.last?.minY ?? 1, 0, accuracy: 1e-6)
    }

    func testGlassPaintsOneRoundedFillAndContainersPaintNothing() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("needs Liquid Glass") }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        host.wantsLayer = true
        window.contentView = host
        let tier = LoomGlassHostView(frame: host.bounds)
        tier.wantsLayer = true
        host.addSubview(tier)
        let container = NSGlassEffectContainerView(frame: host.bounds)
        let members = NSView(frame: host.bounds)
        container.contentView = members
        tier.addSubview(container)
        let glass = NSGlassEffectView(frame: CGRect(x: 20, y: 20, width: 100, height: 40))
        glass.cornerRadius = 20
        glass.tintColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5)
        let content = NSView(frame: glass.bounds)
        content.wantsLayer = true
        content.layer?.backgroundColor = color(green)
        glass.contentView = content
        members.addSubview(glass)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        final class Fill: GPUIMirrorHook {
            func paint(_ node: GPUIMirrorNode, in mirror: GPUIMirror) -> GPUIMirrorPainted {
                mirror.emit(.quad(.init(rect: node.rect, radii: node.radii, fill: 0xFFFFFFFF)))
                return .paint
            }
        }
        mirror.hook = Fill()
        mirror.frame(root: try XCTUnwrap(host.layer), size: host.bounds.size, scale: 2, time: 1, sink: sink)
        let radii = GPUIRadii(topLeft: 20, topRight: 20, bottomRight: 20, bottomLeft: 20)
        XCTAssertEqual(sink.quads.map(\.fill), [0xFFFFFFFF, 0xFF000080, green])
        XCTAssertEqual(sink.quads.prefix(2).map(\.radii), [radii, radii])
        XCTAssertEqual(sink.quads.first?.rect.size, CGSize(width: 100, height: 40))
    }

    func testTextViewsAreNative() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        host.wantsLayer = true
        window.contentView = host
        let text = NSTextView(frame: CGRect(x: 10, y: 20, width: 30, height: 40))
        text.wantsLayer = true
        host.addSubview(text)
        window.displayIfNeeded()
        guard let layer = host.layer, text.layer != nil else { return XCTFail("no layers") }
        let result = mirror.frame(root: layer, size: host.bounds.size, scale: 2, time: 1, sink: sink)
        XCTAssertEqual(result.natives, [CGRect(x: 10, y: 20, width: 30, height: 40)])
    }

    func testAnimationsUsePresentationValues() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        descriptor.usage = [.renderTarget]
        let renderer = CARenderer(mtlTexture: try XCTUnwrap(device.makeTexture(descriptor: descriptor)))
        renderer.layer = root
        defer { renderer.layer = nil }
        let layer = box(0, 0, 10, 10, red)
        layer.speed = 0
        layer.timeOffset = 1
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = 5
        move.toValue = 105
        move.duration = 1
        move.timeOffset = 0.5
        layer.add(move, forKey: "move")
        CATransaction.flush()
        XCTAssertTrue(record().animates)
        XCTAssertEqual(sink.quads.first?.rect.minX ?? 0, 50, accuracy: 0.01)
        XCTAssertEqual(layer.position.x, 5)
        layer.removeAllAnimations()
        CATransaction.flush()
        XCTAssertFalse(record().animates)
        XCTAssertEqual(sink.quads.first?.rect.minX, 0)
    }

    private final class CountingLayer: LoomLayer {
        private(set) var copies = 0

        override func presentation() -> Self? {
            copies += 1
            return super.presentation()
        }
    }

    private func attached() throws -> CARenderer {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        descriptor.usage = [.renderTarget]
        let texture = try XCTUnwrap(MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: descriptor))
        let renderer = CARenderer(mtlTexture: texture)
        renderer.layer = root
        return renderer
    }

    private func moving(_ frame: CGRect, _ animations: CAAnimation..., contents: CGImage? = nil) -> CountingLayer {
        let layer = CountingLayer()
        layer.frame = frame
        layer.backgroundColor = color(red)
        if let contents {
            layer.contents = contents
            layer.contentsGravity = .center
        }
        root.addSublayer(layer)
        for (index, animation) in animations.enumerated() {
            animation.duration = 1000
            layer.add(animation, forKey: "a\(index)")
        }
        return layer
    }

    private func basic(_ path: String, _ from: Any?, _ to: Any?) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        return animation
    }

    private func frames(_ path: String, _ values: [Any], curve: CAMediaTimingFunction? = nil) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.timingFunctions = curve.map { Array(repeating: $0, count: values.count - 1) }
        return animation
    }

    func testAnimatedLayersThatStayOutsideAreNotCopied() throws {
        let renderer = try attached()
        defer { renderer.layer = nil }
        let away = CGRect(x: 0, y: 300, width: 20, height: 20)
        let layers = [
            moving(away, basic("opacity", 0, 1)),
            moving(away, frames("transform.scale", [1, 1.5, 0.9, 1]), frames("transform.rotation.z", [0, -0.3, 0.2, 0])),
            moving(away, basic("transform.scale", 1, 3), basic("backgroundColor", color(red), color(green))),
            moving(away, basic("opacity", 0, 1), contents: try image(80, 80)),
            moving(away, basic("position", CGPoint(x: 10, y: 310), CGPoint(x: 90, y: 200))),
        ]
        let clipping = moving(away, basic("opacity", 0, 1))
        clipping.masksToBounds = true
        box(0, -300, 20, 20, blue, in: clipping)
        let inside = moving(CGRect(x: 10, y: 10, width: 20, height: 20), basic("opacity", 1, 1))
        CATransaction.flush()

        XCTAssertTrue(record().animates)
        XCTAssertEqual(layers.map(\.copies), [0, 0, 0, 0, 0])
        XCTAssertEqual(clipping.copies, 0)
        XCTAssertEqual(inside.copies, 1)
        XCTAssertEqual(sink.quads.map(\.rect), [CGRect(x: 10, y: 10, width: 20, height: 20)])
    }

    func testAnimatedLayersThatMayComeIntoViewAreDrawn() throws {
        let renderer = try attached()
        defer { renderer.layer = nil }
        let below = CGRect(x: 0, y: 110, width: 20, height: 20)
        let overshoot = CAMediaTimingFunction(controlPoints: 0.3, 3, 0.6, 1)
        let additive = frames("transform.scale", [2, 2])
        additive.isAdditive = true
        let shadowed = moving(below, basic("opacity", 1, 1))
        shadowed.shadowOpacity = 1
        let parent = moving(below, basic("opacity", 1, 1))
        box(0, -50, 10, 10, blue, in: parent)
        let layers = [
            moving(below, basic("position", CGPoint(x: 50, y: 50), CGPoint(x: 50, y: 50))),
            moving(below, basic("position", CGPoint(x: 10, y: 90), CGPoint(x: 10, y: 200)), basic("opacity", 1, 1)),
            moving(below, frames("position", [CGPoint(x: 10, y: 120), CGPoint(x: 10, y: 200)], curve: overshoot)),
            moving(below, basic("transform.translation.y", -60, -60)),
            moving(below, basic("transform.scale", 4, 4)),
            moving(below, frames("transform.scale", [1, 1.5], curve: overshoot)),
            moving(below, additive),
            moving(below, basic("transform.scale", nil, 1)),
            moving(below, basic("opacity", 1, 1), contents: try image(100, 100)),
            shadowed,
            parent,
        ]
        CATransaction.flush()

        record()
        XCTAssertEqual(layers.map(\.copies), Array(repeating: 1, count: layers.count))
        XCTAssertEqual(sink.images.count, 1)
        XCTAssertTrue(sink.quads.contains { $0.fill == blue })
        XCTAssertTrue(sink.quads.contains { $0.rect == CGRect(x: 40, y: 40, width: 20, height: 20) })
        XCTAssertTrue(sink.quads.contains { $0.rect == CGRect(x: 0, y: 50, width: 20, height: 20) })
        XCTAssertTrue(sink.quads.contains { $0.rect == CGRect(x: -30, y: 80, width: 80, height: 80) })
    }

    func testLayersAreCheckedAgainWhenAnimationsChange() throws {
        let renderer = try attached()
        defer { renderer.layer = nil }
        let layer = moving(CGRect(x: 0, y: 300, width: 20, height: 20), basic("opacity", 0, 1))
        CATransaction.flush()
        XCTAssertTrue(record().animates)
        XCTAssertEqual(layer.copies, 0)

        layer.removeAllAnimations()
        XCTAssertFalse(record().animates)
        XCTAssertEqual(layer.motionReach, .still)

        layer.animating = true
        layer.curve = LoomCurve(kind: .timing("easeOut"), duration: 1000, delay: 0)
        layer.position = CGPoint(x: 10, y: 400)
        XCTAssertFalse(layer.animationKeys()?.isEmpty ?? true)
        let copies = layer.copies
        XCTAssertTrue(record().animates)
        XCTAssertEqual(layer.motionReach, .anywhere)
        XCTAssertEqual(layer.copies, copies + 1)
    }

    func testRandomTreesMatchCoreAnimationGeometry() throws {
        var generator = Seeded(state: 7)
        func number(_ range: ClosedRange<CGFloat>) -> CGFloat { CGFloat.random(in: range, using: &generator) }
        for _ in 0 ..< 200 {
            root.sublayers = nil
            root.isGeometryFlipped = Bool.random(using: &generator)
            var parent = root
            for _ in 0 ..< 4 {
                let layer = CALayer()
                layer.anchorPoint = CGPoint(x: number(0 ... 1), y: number(0 ... 1))
                layer.bounds = CGRect(x: number(-20 ... 20), y: number(-20 ... 20), width: number(5 ... 60), height: number(5 ... 60))
                layer.position = CGPoint(x: number(20 ... 60), y: number(20 ... 60))
                layer.isGeometryFlipped = Bool.random(using: &generator)
                if Bool.random(using: &generator) { layer.transform = CATransform3DMakeRotation(number(-3 ... 3), 0, 0, 1) }
                if Bool.random(using: &generator) { layer.transform = CATransform3DScale(layer.transform, number(0.5 ... 2), number(0.5 ... 2), 1) }
                if Bool.random(using: &generator) { layer.sublayerTransform = CATransform3DMakeTranslation(number(-9 ... 9), number(-9 ... 9), 0) }
                parent.addSublayer(layer)
                parent = layer
            }
            parent.backgroundColor = color(red)
            mirror.frame(root: root, size: CGSize(width: 200, height: 100), scale: 2, time: 1, sink: sink)
            var transform = CGAffineTransform.identity
            var quad: GPUIQuad?
            for item in sink.items {
                if case let .pushTransform(next) = item { transform = next.concatenating(transform) }
                if case let .quad(found) = item { quad = found }
            }
            guard let quad else { continue }
            let bounds = parent.bounds
            let corners = [bounds.origin, CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.minX, y: bounds.maxY)].map { corner -> CGPoint in
                let point = parent.convert(corner, to: root)
                return root.isGeometryFlipped ? point : CGPoint(x: point.x, y: 100 - point.y)
            }
            let drawn = [CGPoint(x: quad.rect.minX, y: quad.rect.minY), CGPoint(x: quad.rect.maxX, y: quad.rect.minY),
                         CGPoint(x: quad.rect.minX, y: quad.rect.maxY), CGPoint(x: quad.rect.maxX, y: quad.rect.maxY)].map { $0.applying(transform) }
            for corner in corners {
                XCTAssertTrue(drawn.contains { hypot($0.x - corner.x, $0.y - corner.y) < 0.01 }, "\(corner) not in \(drawn)")
            }
        }
    }

    func testEncoderRecordsHaveDeclaredSizes() throws {
        let layer = box(0, 0, 40, 40, red)
        layer.contents = try image(3, 2)
        layer.transform = CATransform3DMakeRotation(1, 0, 0, 1)
        layer.opacity = 0.5
        let encoder = GPUIDisplayEncoder()
        encoder.begin(sequence: 1, time: 2)
        let resource = GPUIResource(handle: 9)
        encoder.register(path: resource, commands: [.init(verb: .move), .init(verb: .cubic)])
        encoder.draw(.path(.init(resource: resource, paint: .stroke, color: red, dashes: [1, 2, 3])))
        encoder.draw(.gradient(.init(kind: .sweep, rect: .zero, start: .zero, end: .zero, stops: [.init(location: 0, color: red), .init(location: 1, color: blue)])))
        encoder.release(path: resource)
        encoder.release(image: resource)
        encoder.end()
        XCTAssertEqual(try opcodes(encoder.take()), [1, 15, 6, 65, 16, 14, 2])
        let frame = mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1)
        XCTAssertEqual(try opcodes(frame.data), [1, 13, 11, 9, 3, 5, 10, 12, 2])
    }

    func testEncoderKeepsPixelsBetweenTheirRecords() throws {
        let encoder = GPUIDisplayEncoder()
        let second = Data((0 ..< 8).map { UInt8(200 + $0) })
        for bytesPerRow in [8, 9] {
            let first = Data((0 ..< bytesPerRow * 2).map { UInt8($0) })
            encoder.begin(sequence: 1, time: 2)
            XCTAssertFalse(encoder.hasPixels)
            encoder.register(GPUIImageUpload(resource: .init(handle: 1), width: 2, height: 2, bytesPerRow: bytesPerRow, bgra: first))
            encoder.register(GPUIImageUpload(resource: .init(handle: 2), width: 2, height: 1, bytesPerRow: 8, bgra: second))
            encoder.draw(.popClip)
            encoder.end()
            XCTAssertTrue(encoder.hasPixels)
            let data = encoder.take()
            XCTAssertFalse(encoder.hasPixels)
            XCTAssertEqual(try opcodes(data), [1, 13, 13, 8, 2])
            let firstEnd = 68 + first.count
            let secondStart = firstEnd + 36
            XCTAssertEqual(data.count, secondStart + second.count + 8 + 8)
            XCTAssertEqual(data.subdata(in: 68 ..< firstEnd), first)
            XCTAssertEqual(data.subdata(in: secondStart ..< secondStart + second.count), second)
        }
    }

    private func opcodes(_ data: Data) throws -> [UInt32] {
        let bytes = [UInt8](data)
        func word(_ index: Int) -> UInt32 { (0 ..< 4).reduce(0) { $0 | UInt32(bytes[index + $1]) << (8 * UInt32($1)) } }
        let fixed: [UInt32: Int] = [1: 32, 2: 8, 3: 72, 5: 76, 7: 40, 8: 8, 9: 12, 10: 8, 11: 32, 12: 8, 14: 24, 16: 24]
        var result: [UInt32] = []
        var index = 0
        while index < bytes.count {
            let opcode = word(index), length = Int(word(index + 4))
            guard length >= 8, index + length <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
            if let expected = fixed[opcode] { XCTAssertEqual(length, expected, "opcode \(opcode)") }
            if opcode == 6 { XCTAssertEqual(length, 68 + 4 * Int(word(index + length - 16))) }
            if opcode == 15 { XCTAssertEqual(length, 28 + 28 * Int(word(index + 24))) }
            if opcode == 13 { XCTAssertEqual(length, 36 + Int(word(index + 28) * word(index + 32))) }
            result.append(opcode)
            index += length
        }
        return result
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ state >> 29
        }
    }
}
#endif
