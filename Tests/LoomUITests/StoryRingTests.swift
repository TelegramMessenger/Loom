import AppKit
import XCTest
import LoomCoreAnimation
import LoomCoreAnimationCA
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class StoryRingTests: XCTestCase {
    static let behaviors = [
        "1. StoryRing takes only labelled values from its vocabulary, once each, and stores them as one storyRing record",
        "2. The line is the active width when the ring is active (default: unseen > 0), else the seen width",
        "3. 2 to 49 stories draw one segment each, unless live, rounded or the gap (3 pt x spacing) is under 2 pt; the seen ones first from the top, clockwise",
        "4. Seen segments take the seen colours, unseen ones the active colours: live, else close friends, else the basic colours",
        "5. One ring draws the active colours when active or live, else the seen colours",
        "6. Every gradient runs from the first colour at the top to the last at the bottom",
        "7. The seen colours default to #D8D8E1, or secondary at 50 % in a dark theme",
        "8. Loading cross-fades the ring into the opening dashes and back; the dashes ignore custom colours (green/blue, close friends green, seen when inactive) unless loadingColors names them",
        "9. An upload draws the arc in the basic colours, at least 2.8 %",
        "10. Only a change of the drawing redraws the ring; loading never does",
        "11. A recycled layer forgets its ring",
        "12. The ring fills its frame: a 120 pt element strokes a 120 pt circle",
        "13. The story viewer opens from the avatar inside the ring, never the ring: interactionView(id:) on the avatar gives the inset photo rect, and holding it hides the avatar while the ring stays",
    ]

    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static let source = """
    state ring = ["count": 2, "unseen": 1, "loading": false]
    ZStack(alignment: .topLeading) {
        StoryRing(count: ring.count, unseen: ring.unseen, colors: ["#00ff00", "#00ff00"], seen: ["#ff0000", "#ff0000"], loading: ring.loading).frame(width: 120, height: 120).id("ring")
    }
    """

    private func makeView() throws -> (LoomView, StoryRingLayer) {
        let doc = try LoomCompiler.compile(Self.source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        let element = try XCTUnwrap(view.element(withId: "ring"))
        let layer = try XCTUnwrap(element.renderObject as? StoryRingLayer)
        return (view, layer)
    }

    private func model(_ fields: [String: Value], dark: Bool = false) -> LoomStoryRingModel {
        LoomStoryRingModel(.record(fields), theme: dark ? .dark : .light)
    }

    private func render(_ model: LoomStoryRingModel, size: CGFloat = 120) -> (CGFloat, CGFloat) -> [UInt8] {
        let scale: CGFloat = 2
        let w = Int(size * scale)
        var data = [UInt8](repeating: 0, count: w * w * 4)
        let ctx = CGContext(data: &data, width: w, height: w, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size)
        ctx.scaleBy(x: 1, y: -1)
        model.draw(in: ctx, size: CGSize(width: size, height: size))
        let snapshot = data
        return { x, y in
            let px = Int(x * scale), row = Int(y * scale)
            let i = (row * w + px) * 4
            return Array(snapshot[i ..< i + 4])
        }
    }

    private func assertColor(_ pixel: [UInt8], _ rgb: [Int], _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(pixel[3], 250, message, file: file, line: line)
        for (channel, expected) in zip(pixel.prefix(3), rgb) {
            XCTAssertLessThanOrEqual(abs(Int(channel) - expected), 16, message, file: file, line: line)
        }
    }

    func testVocabulary() throws {
        XCTAssertEqual(NodeKind.named("StoryRing"), .storyRing, Self.behaviors[0])
        XCTAssertTrue(LoomSyntax.views.contains("StoryRing"), Self.behaviors[0])
        XCTAssertThrowsError(try LoomCompiler.compile("ZStack { StoryRing(count: 2, bogus: 1) }"), Self.behaviors[0])
        XCTAssertThrowsError(try LoomCompiler.compile("ZStack { StoryRing(2) }"), Self.behaviors[0])
        XCTAssertThrowsError(try LoomCompiler.compile("ZStack { StoryRing(count: 2, count: 3) }"), Self.behaviors[0])
        let doc = try LoomCompiler.compile("ZStack { StoryRing(count: 3, unseen: 1, live: true) }")
        let node = try XCTUnwrap(doc.nodes.first { $0.kind == .storyRing })
        XCTAssertEqual(node.props.map(\.key), [.storyRing], Self.behaviors[0])
    }

    func testLineWidthFollowsActive() {
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(1)]).ringWidth, 2, Self.behaviors[1])
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(0)]).ringWidth, 1, Self.behaviors[1])
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(0), "active": .bool(true)]).ringWidth, 2, Self.behaviors[1])
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(2), "lineWidth": .int(3), "seenWidth": .double(1.5)]).ringWidth, 3, Self.behaviors[1])
        XCTAssertEqual(model(["count": .int(3), "unseen": .int(9)]).unseen, 3, Self.behaviors[1])
    }

    func testSegmentationRules() {
        XCTAssertFalse(model(["count": .int(1)]).segmented, Self.behaviors[2])
        XCTAssertTrue(model(["count": .int(2)]).segmented, Self.behaviors[2])
        XCTAssertTrue(model(["count": .int(49)]).segmented, Self.behaviors[2])
        XCTAssertFalse(model(["count": .int(50)]).segmented, Self.behaviors[2])
        XCTAssertFalse(model(["count": .int(5), "live": .bool(true)]).segmented, Self.behaviors[2])
        XCTAssertFalse(model(["count": .int(5), "rounded": .bool(true)]).segmented, Self.behaviors[2])
        XCTAssertFalse(model(["count": .int(5), "spacing": .double(0.6)]).segmented, Self.behaviors[2])
        XCTAssertTrue(model(["count": .int(5), "spacing": .double(0.7)]).segmented, Self.behaviors[2])
        XCTAssertNil(model(["count": .int(49)]).segments(size: CGSize(width: 20, height: 20)), Self.behaviors[2])
    }

    func testSeenAndUnseenSegments() {
        let pixel = render(model(["count": .int(2), "unseen": .int(1), "colors": .list([.string("#00ff00"), .string("#00ff00")]), "seen": .list([.string("#ff0000"), .string("#ff0000")])]))
        assertColor(pixel(119.25, 60), [255, 0, 0], Self.behaviors[3])
        assertColor(pixel(0.75, 60), [0, 255, 0], Self.behaviors[3])
        XCTAssertEqual(pixel(60, 60)[3], 0, Self.behaviors[11])
        XCTAssertEqual(pixel(3, 60)[3], 0, Self.behaviors[11])
    }

    func testHugeCountsAreClamped() {
        let huge = model(["count": .double(1e30), "unseen": .double(1e30)])
        XCTAssertGreaterThan(huge.count, 49)
        XCTAssertEqual(huge.unseen, huge.count)
        let negative = model(["count": .double(-1e30), "unseen": .double(-1e30)])
        XCTAssertEqual(negative.count, 0)
        XCTAssertEqual(negative.unseen, 0)
        XCTAssertEqual(model(["count": .double(3.9), "unseen": .double(1.9)]).unseen, 1)
    }

    func testActiveColourChoice() {
        var m = model(["count": .int(1), "unseen": .int(1), "colors": .string("#0000ff"), "closeColors": .string("#00ff00"), "liveColors": .string("#ff0000")])
        XCTAssertEqual(m.activeColors, [LoomTheme.rgb(0x0000ff), LoomTheme.rgb(0x0000ff)], Self.behaviors[3])
        m.close = true
        XCTAssertEqual(m.activeColors, [LoomTheme.rgb(0x00ff00), LoomTheme.rgb(0x00ff00)], Self.behaviors[3])
        m.live = true
        XCTAssertEqual(m.activeColors, [LoomTheme.rgb(0xff0000), LoomTheme.rgb(0xff0000)], Self.behaviors[3])
        XCTAssertEqual(model([:]).colors, LoomStoryRingModel.basicColors, Self.behaviors[3])
        XCTAssertEqual(model([:]).closeColors, LoomStoryRingModel.closeColors, Self.behaviors[3])
        XCTAssertEqual(model([:]).liveColors, LoomStoryRingModel.liveColors, Self.behaviors[3])
    }

    func testSingleRingColours() {
        let fields: [String: Value] = ["count": .int(1), "colors": .string("#00ff00"), "liveColors": .string("#0000ff"), "seen": .string("#ff0000")]
        var seen = fields
        seen["unseen"] = .int(0)
        assertColor(render(model(seen))(0.25, 60), [255, 0, 0], Self.behaviors[4])
        var active = fields
        active["unseen"] = .int(1)
        assertColor(render(model(active))(0.75, 60), [0, 255, 0], Self.behaviors[4])
        var live = seen
        live["live"] = .bool(true)
        assertColor(render(model(live))(0.25, 60), [0, 0, 255], Self.behaviors[4])
        XCTAssertEqual(render(model(live))(60, 60)[3], 0, Self.behaviors[11])
    }

    func testGradientRunsTopToBottom() {
        let pixel = render(model(["count": .int(1), "unseen": .int(1), "colors": .list([.string("#ff0000"), .string("#0000ff")])]))
        let top = pixel(60, 0.25), bottom = pixel(60, 119.75)
        XCTAssertGreaterThan(top[0], 240, Self.behaviors[5])
        XCTAssertLessThan(top[2], 15, Self.behaviors[5])
        XCTAssertGreaterThan(bottom[2], 240, Self.behaviors[5])
        XCTAssertLessThan(bottom[0], 15, Self.behaviors[5])
    }

    func testSeenDefaults() {
        XCTAssertEqual(model([:]).seen, LoomStoryRingModel.seenLight, Self.behaviors[6])
        let dark = model([:], dark: true).seen
        XCTAssertEqual(dark.count, 2, Self.behaviors[6])
        XCTAssertEqual(dark.first?.alpha ?? 0, 0.5, accuracy: 0.001, Self.behaviors[6])
    }

    func testLoadingColoursIgnoreCustomColours() {
        var m = model(["count": .int(3), "unseen": .int(1), "colors": .string("#123456"), "loading": .bool(true)])
        XCTAssertTrue(m.showsProgress, Self.behaviors[7])
        XCTAssertEqual(m.progressColors, LoomStoryRingModel.basicColors, Self.behaviors[7])
        m.close = true
        XCTAssertEqual(m.progressColors, LoomStoryRingModel.closeColors, Self.behaviors[7])
        m.active = false
        XCTAssertEqual(m.progressColors, m.seen, Self.behaviors[7])
        XCTAssertEqual(m.progressWidth, 1, Self.behaviors[7])
        m.loadingColors = [LoomTheme.rgb(0xFF3777), LoomTheme.rgb(0xFF2D55)]
        XCTAssertEqual(m.progressColors, [LoomTheme.rgb(0xFF3777), LoomTheme.rgb(0xFF2D55)], Self.behaviors[7])
        XCTAssertEqual(m.drawing, model(["count": .int(3), "unseen": .int(1), "colors": .string("#123456"), "close": .bool(true), "active": .bool(false)]).drawing, Self.behaviors[9])
    }

    func testLoadingColoursParse() {
        let m = model(["count": .int(1), "unseen": .int(1), "loading": .bool(true), "loadingColors": .list([.string("#FF3777"), .string("#FF2D55")])])
        XCTAssertEqual(m.progressColors, [LoomTheme.rgb(0xFF3777), LoomTheme.rgb(0xFF2D55)], Self.behaviors[7])
        let plain = model(["count": .int(1), "unseen": .int(1), "loading": .bool(true)])
        XCTAssertEqual(plain.progressColors, LoomStoryRingModel.basicColors, Self.behaviors[7])
    }

    func testUploadArc() {
        let m = model(["count": .int(3), "unseen": .int(0), "colors": .string("#123456"), "upload": .double(0.01)])
        XCTAssertTrue(m.showsProgress, Self.behaviors[8])
        XCTAssertEqual(m.progressColors, [LoomTheme.rgb(0x123456), LoomTheme.rgb(0x123456)], Self.behaviors[8])
        XCTAssertEqual(m.progressValue, 0.028, Self.behaviors[8])
        XCTAssertEqual(m.progressWidth, 2, Self.behaviors[8])
    }

    func testLoadingMaskSwitchesToUploadAndReusesItsStroke() throws {
        #if DEBUG && os(macOS)
        try XCTSkipIf(LoomGPUIOverlay.enabled, "This test inspects CA masks. GPUIOverlayTests checks the Metal surface.")
        #endif
        CATransaction.begin()
        defer { CATransaction.commit() }
        let layer = StoryRingLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        var value = model(["loading": .bool(true), "active": .bool(true)])
        layer.apply(value)
        let paint = try XCTUnwrap(layer.sublayers?.last as? LoomCAGradient)
        XCTAssertEqual(paint.startPoint, .zero)
        XCTAssertEqual(paint.endPoint, CGPoint(x: 0, y: 1))
        XCTAssertTrue(paint.action(forKey: "colors") is NSNull)
        let copies = try XCTUnwrap(paint.mask as? CAReplicatorLayer)
        XCTAssertEqual(copies.instanceCount, 30)
        XCTAssertEqual(copies.instanceDelay, 0.025)
        XCTAssertEqual(copies.animation(forKey: "rotation")?.duration, 4)
        let dash = try XCTUnwrap(copies.sublayers?.first as? CAShapeLayer)
        let trim = try XCTUnwrap(dash.animation(forKey: "dash") as? CAKeyframeAnimation)
        XCTAssertEqual(trim.keyTimes, [0, 0.45, 0.55, 1])
        XCTAssertEqual(trim.duration, 2.5)
        XCTAssertEqual(dash.path?.boundingBox, CGRect(x: 1, y: 1, width: 42, height: 42))
        value.upload = 0.5
        layer.apply(value)
        XCTAssertTrue(paint.mask === dash)
        XCTAssertNil(dash.animation(forKey: "dash"))
        XCTAssertEqual(dash.strokeEnd, 0.5)
        XCTAssertEqual(dash.animation(forKey: "rotation")?.duration, 2)
        layer.bounds.size = CGSize(width: 80, height: 80)
        layer.layoutSublayers()
        XCTAssertEqual(dash.path?.boundingBox.width, 78)
        value.upload = nil
        layer.apply(value)
        XCTAssertTrue(paint.mask?.sublayers?.first === dash)
        XCTAssertNil(dash.animation(forKey: "rotation"))
        layer.reset()
        XCTAssertNil(paint.superlayer)
    }

    func testTransactionRetargetsAnUploadAtLayerTime() throws {
        CATransaction.begin()
        defer { CATransaction.commit() }
        let frame = LoomAnimationTransaction(targetTime: 15)
        let gradient = LoomCAGradient()
        gradient.speed = 0.5
        let rect = CGRect(x: 0, y: 0, width: 24, height: 24)
        let stroke = LoomEllipseStroke(rect: rect, width: 1)
        gradient.apply(.init(bounds: rect, stroke: stroke, end: 0.2), in: frame)
        gradient.apply(.init(bounds: rect, stroke: stroke, end: 0.6), in: frame, transition: 0.3)
        let mask = try XCTUnwrap(gradient.mask as? CAShapeLayer)
        let trim = try XCTUnwrap(mask.animation(forKey: "strokeEnd") as? CABasicAnimation)
        XCTAssertEqual(trim.beginTime, mask.convertTime(15, from: nil))
        XCTAssertEqual(trim.toValue as? Double, 0.6)
        XCTAssertEqual(mask.strokeEnd, 0.6)
        XCTAssertEqual(trim.duration, 0.3)
        XCTAssertEqual(mask.animationKeys(), ["strokeEnd"])
        gradient.apply(.init(bounds: rect, stroke: stroke, end: 1), in: frame)
        XCTAssertNil(mask.animation(forKey: "strokeEnd"))
        XCTAssertEqual(mask.strokeEnd, 1)
    }

    func testFrameClockSharesAndRestoresTheTransactionTime() throws {
        let (view, _) = try makeView()
        let clock = LoomFrameClock(view: view)
        var samples: [Double?] = []
        let cancel = clock.add(maxFps: 0) { _ in
            samples.append(LoomFrameCommit.transaction.targetTime)
            LoomFrameCommit.frame(bracket: true) {
                samples.append(LoomFrameCommit.transaction.targetTime)
            }
        }
        defer { cancel() }
        clock.deliver(42)
        XCTAssertEqual(samples, [42, 42])
        XCTAssertNil(LoomFrameCommit.transaction.targetTime)
    }

    func testEqualRingsShareOneImage() throws {
        LoomStoryRingImage.cache.removeAll()
        defer { LoomStoryRingImage.cache.removeAll() }
        func ring(_ fields: [String: Value], side: CGFloat = 44, scale: CGFloat = 2, space: CGColorSpace = LoomRasterSpace.sRGB) -> StoryRingLayer {
            let layer = StoryRingLayer()
            layer.contentsScale = scale
            layer.rasterSpace = space
            layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.apply(model(fields))
            return layer
        }
        func image(_ layer: StoryRingLayer) throws -> CGImage { try XCTUnwrap(layer.ringLayer.contents as! CGImage?) }
        let fields: [String: Value] = ["count": .int(3), "unseen": .int(1)]
        let first = ring(fields)
        let shared = try image(first)
        XCTAssertEqual(shared.width, 88)
        XCTAssertEqual(first.ringLayer.contentsScale, 2)
        XCTAssertTrue(try image(ring(fields)) === shared)
        XCTAssertTrue(try image(ring(fields.merging(["loading": .bool(true)]) { $1 })) === shared)
        XCTAssertTrue(try image(ring(fields.merging(["upload": .double(0.5)]) { $1 })) === shared)
        XCTAssertEqual(LoomStoryRingImage.cache.count, 1)
        let others = try [
            ring(["count": .int(3), "unseen": .int(2)]),
            ring(fields.merging(["colors": .string("#0000ff")]) { $1 }),
            ring(fields, side: 60),
            ring(fields, scale: 1),
            ring(fields, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))),
        ].map(image)
        XCTAssertEqual(Set((others + [shared]).map(ObjectIdentifier.init)).count, others.count + 1)

        first.reset()
        XCTAssertNil(first.ringLayer.contents)
        first.apply(model(fields))
        XCTAssertTrue(try image(first) === shared, "a reused layer takes the shared image")
        first.bounds.size = CGSize(width: 60, height: 60)
        first.layoutSublayers()
        XCTAssertTrue(try image(first) === others[2], "a resized ring takes the image of its new size")
        let moved = ring(fields)
        moved.rasterSpace = try XCTUnwrap(others[4].colorSpace)
        XCTAssertTrue(try image(moved) === others[4], "a new colour space takes its own image at once")
        LoomCaches.purge()
        XCTAssertEqual(LoomStoryRingImage.cache.count, 0)
        XCTAssertTrue(try image(first) === others[2], "a purge keeps the image on screen")
    }

    func testSharedImageHasThePixelsOfTheDrawing() throws {
        for fields in [["count": .int(4), "unseen": .int(1)], ["count": .int(1), "active": .bool(true)], ["count": .int(2), "rounded": .bool(true)], ["live": .bool(true)]] as [[String: Value]] {
            let ring = model(fields)
            let image = try XCTUnwrap(LoomStoryRingImage(model: ring, size: CGSize(width: 120, height: 120), scale: 2, space: LoomRasterSpace.sRGB).image())
            var data = [UInt8](repeating: 0, count: 240 * 240 * 4)
            let copy = try XCTUnwrap(CGContext(data: &data, width: 240, height: 240, bitsPerComponent: 8, bytesPerRow: 960, space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            copy.draw(image, in: CGRect(x: 0, y: 0, width: 240, height: 240))
            let pixel = render(ring)
            for y in stride(from: 0, to: 240, by: 3) {
                for x in stride(from: 0, to: 240, by: 3) {
                    let i = (y * 240 + x) * 4
                    XCTAssertEqual(Array(data[i ..< i + 4]), pixel(CGFloat(x) / 2, CGFloat(y) / 2), "\(fields) \(x) \(y)")
                }
            }
        }
    }

    func testLoadingCrossFadeAndRedraws() throws {
        let (view, layer) = try makeView()
        CATransaction.begin()
        defer { CATransaction.commit() }
        let draws = layer.draws
        XCTAssertFalse(layer.showsProgress, Self.behaviors[7])
        view.runtime.set("ring", .record(["count": .int(2), "unseen": .int(1), "loading": .bool(true)]))
        view.updateNow()
        XCTAssertTrue(layer.showsProgress, Self.behaviors[7])
        XCTAssertEqual(layer.ringLayer.opacity, 0, Self.behaviors[7])
        XCTAssertNotNil(layer.ringLayer.animation(forKey: "storyRingOpacity"), Self.behaviors[7])
        XCTAssertEqual(layer.draws, draws, Self.behaviors[9])
        view.runtime.set("ring", .record(["count": .int(2), "unseen": .int(1), "loading": .bool(false)]))
        view.updateNow()
        XCTAssertFalse(layer.showsProgress, Self.behaviors[7])
        XCTAssertEqual(layer.ringLayer.opacity, 1, Self.behaviors[7])
        XCTAssertEqual(layer.draws, draws, Self.behaviors[9])
        view.runtime.set("ring", .record(["count": .int(3), "unseen": .int(1), "loading": .bool(false)]))
        view.updateNow()
        XCTAssertEqual(layer.draws, draws + 1, Self.behaviors[9])
    }

    func testFadedProgressLeavesInsideTheNextFrameWhileFramesRun() throws {
        let (view, layer) = try makeView()
        view.runtime.set("ring", .record(["count": .int(2), "unseen": .int(1), "loading": .bool(true)]))
        view.updateNow()
        CATransaction.flush()
        let shown = layer.sublayers?.count ?? 0
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        view.runtime.set("ring", .record(["count": .int(2), "unseen": .int(1), "loading": .bool(false)]))
        view.updateNow()
        CATransaction.flush()
        XCTAssertFalse(layer.showsProgress)
        XCTAssertEqual(layer.sublayers?.count ?? 0, shown, "the fading progress left before its fade ended")
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(layer.sublayers?.count ?? 0, shown, "the faded progress left outside a frame")
        LoomFrameCommit.frame(bracket: true) {}
        XCTAssertEqual(layer.sublayers?.count ?? 0, shown - 1)
    }

    func testOpenAnimationSourceIsTheAvatar() throws {
        let doc = try LoomCompiler.compile("""
        ZStack(alignment: .topLeading) {
            StoryRing(count: 3, unseen: 1).frame(width: 120, height: 120).id("ring")
            Rect().fill("#336699").frame(width: 114, height: 114).margin(leading: 3, top: 3).cornerRadius(57).id("avatar")
        }
        """)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 120, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 120), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        let proxy = try XCTUnwrap(view.interactionView(id: "avatar") as? LoomInteractionView, Self.behaviors[12])
        XCTAssertEqual(proxy.frame, NSRect(x: 3, y: 3, width: 114, height: 114), Self.behaviors[12])
        let avatar = try XCTUnwrap(view.element(withId: "avatar")?.renderObject as? CALayer)
        let ring = try XCTUnwrap(view.element(withId: "ring")?.renderObject as? StoryRingLayer)
        proxy.isHidden = true
        XCTAssertTrue(avatar.isHidden, Self.behaviors[12])
        XCTAssertFalse(ring.isHidden, Self.behaviors[12])
        proxy.isHidden = false
        XCTAssertFalse(avatar.isHidden, Self.behaviors[12])
    }

    func testHostedAvatarTransitionSnapshotsOnlyThePhoto() throws {
        final class Photo: LoomHostedLayer, LoomInteractionSnapshotSource {
            let layer = CALayer()
            var interactionSnapshot: CGImage?
            func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
        }
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(NSColor.systemBlue.cgColor)
        canvas.fillEllipse(in: CGRect(x: 0, y: 0, width: 60, height: 60))
        let photo = Photo()
        let raster = try XCTUnwrap(canvas.makeImage())
        photo.layer.contents = raster
        photo.interactionSnapshot = raster
        let document = try LoomCompiler.compile("""
        ZStack(alignment: .topLeading) {
            StoryRing(count: 3, unseen: 1).frame(width: 36, height: 36).id("ring")
            Media("probe:avatar").frame(width: 30, height: 30).margin(leading: 3, top: 3).id("avatar")
            Rect().fill("#ff0000").frame(width: 15, height: 15).margin(leading: 8, top: 8)
        }
        """)
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 36, height: 36), rendersInitially: false)
        view.hostedLayerFilter = { $0.style.image == "probe:avatar" }
        view.hostedLayers = { _ in photo }
        view.updateNow()
        let proxy = try XCTUnwrap(view.interactionView(id: "avatar") as? LoomInteractionView)
        XCTAssertEqual(proxy.frame, CGRect(x: 3, y: 3, width: 30, height: 30))
        XCTAssertTrue(proxy.elementSnapshot === raster)
        photo.interactionSnapshot = nil
        XCTAssertNil(proxy.elementSnapshot)
        photo.interactionSnapshot = raster
        let withoutCapture = try XCTUnwrap(view.interactionView(id: "avatar", capturesSnapshot: false) as? LoomInteractionView)
        XCTAssertTrue(proxy === withoutCapture)
        XCTAssertNil(withoutCapture.elementSnapshot)
        XCTAssertTrue((view.interactionView(id: "avatar") as? LoomInteractionView)?.elementSnapshot === raster)
    }

    func testFrameAndRecycle() throws {
        let (_, layer) = try makeView()
        XCTAssertEqual(layer.bounds.size, CGSize(width: 120, height: 120), Self.behaviors[11])
        XCTAssertEqual(layer.ringLayer.frame, layer.bounds, Self.behaviors[11])
        XCTAssertNotNil(layer.model, Self.behaviors[10])
        layer.reset()
        XCTAssertNil(layer.model, Self.behaviors[10])
        XCTAssertFalse(layer.showsProgress, Self.behaviors[10])
    }
}
