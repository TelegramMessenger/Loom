#if DEBUG && os(macOS)
import AppKit
import LoomCompiler
import LoomCoreAnimation
import XCTest
@testable import LoomUI

final class GPUIOverlayTests: XCTestCase {
    private func waitForImage(_ overlay: CALayer) throws -> CGImage {
        let deadline = Date(timeIntervalSinceNow: 5)
        while overlay.contents == nil && overlay.borderWidth == 0 && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return try XCTUnwrap(overlay.contents) as! CGImage
    }

    func testUnsupportedGradientIsVisible() {
        let overlay = LoomGPUIOverlay()
        let bounds = CGRect(x: 0, y: 0, width: 60, height: 60)
        let model = LoomStrokeLayer(bounds: bounds, stroke: .init(rect: bounds.insetBy(dx: 2, dy: 2), width: 4), end: 1)
        let paint = LoomLinearGradient(start: .zero, end: .init(x: 0, y: 1), colors: Array(repeating: NSColor.red.cgColor, count: 3))
        overlay.apply(model, paint: paint, scale: 2, rotation: .init(.rotation, .tween(0, 1), duration: 1), trim: nil, animated: false, view: nil)
        XCTAssertEqual(overlay.frame, bounds)
        XCTAssertEqual(overlay.borderColor, NSColor.magenta.cgColor)
        XCTAssertEqual(overlay.borderWidth, 2)
        XCTAssertNil(overlay.contents)
    }

    func testBackendSelectionAndReuse() throws {
        let ring = StoryRingLayer()
        ring.bounds = CGRect(x: 0, y: 0, width: 120, height: 120)
        var model = LoomStoryRingModel()
        model.upload = 0.25
        let saved = LoomFrameCommit.transaction
        defer { LoomFrameCommit.transaction = saved }
        LoomFrameCommit.transaction = .init(targetTime: 1)
        ring.apply(model)
        let overlay = try XCTUnwrap(ring.sublayers?.last)
        if ProcessInfo.processInfo.environment["LOOM_BACKEND"] == "gpui" {
            XCTAssertTrue(overlay is LoomGPUIOverlay)
            XCTAssertNil(overlay.mask)
            func pixels() throws -> Data {
                let image = try waitForImage(overlay)
                return try XCTUnwrap(image.dataProvider?.data) as Data
            }
            let arc = try pixels()
            let count = { (data: Data) in stride(from: 3, to: data.count, by: 4).filter { data[$0] > 127 }.count }
            XCTAssertTrue((150...220).contains(count(arc)))
            overlay.contents = nil
            LoomFrameCommit.transaction = .init(targetTime: 1.5)
            ring.apply(model)
            let rotated = try pixels()
            XCTAssertNotEqual(arc, rotated)
            XCTAssertEqual(count(arc), count(rotated), accuracy: 5)
            overlay.contents = nil
            model.upload = nil
            model.loading = true
            model.active = true
            ring.apply(model)
            XCTAssertTrue((680...800).contains(count(try pixels())))
            overlay.contents = nil
            LoomFrameCommit.transaction = .init(targetTime: 2.75)
            ring.apply(model)
            let dashes = try pixels()
            XCTAssertTrue((100...620).contains(count(dashes)))
            XCTAssertTrue(overlay === ring.sublayers?.last)
        } else {
            XCTAssertTrue(overlay is CAGradientLayer)
            XCTAssertTrue(overlay.mask is CAShapeLayer)
        }
        ring.reset()
        XCTAssertNil(overlay.superlayer)
    }

    func testLoadingRingsShareFrameTicksAndRefreshOnColorSpaceChanges() throws {
        try XCTSkipUnless(LoomGPUIOverlay.enabled, "Requires the GPUI backend")
        let document = try LoomCompiler.compile("Text(\"Stories\")")
        let view = LoomView(document: document, trust: .app)
        let clock = LoomFrameClock(view: view)
        view.frameClock = clock
        clock.drive(period: 1.0 / 60, from: 1)
        var model = LoomStoryRingModel()
        model.loading = true
        func ring(_ side: CGFloat, in host: LoomView?, space: CGColorSpace = LoomRasterSpace.sRGB) -> StoryRingLayer {
            let ring = StoryRingLayer()
            ring.gpuiView = host
            ring.rasterSpace = space
            ring.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            ring.apply(model)
            return ring
        }
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let rings = [ring(60, in: view), ring(60, in: view, space: p3)]
        let overlays = try rings.map { try XCTUnwrap($0.sublayers?.last) }
        defer { rings.forEach { $0.reset() } }
        func waitForEarlierRenders() throws {
            let last = ring(48, in: nil)
            _ = try waitForImage(XCTUnwrap(last.sublayers?.last))
        }

        try waitForEarlierRenders()
        let initial = try overlays.map(waitForImage)
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["LOOM_GPUI_BUNDLE"])
        let bridge = try XCTUnwrap(Bundle(path: path)?.principalClass as? ValueTransformer.Type).init()
        let bgra = bridge.transformedValue(["ringBGRA"]) as? Bool == true
        XCTAssertEqual(initial[0].alphaInfo, bgra ? .premultipliedFirst : .last)
        XCTAssertEqual(initial[1].alphaInfo, .last)
        clock.advanceManual(to: 1.25)
        try waitForEarlierRenders()
        for (overlay, image) in zip(overlays, initial) {
            XCTAssertTrue(try waitForImage(overlay) === image)
        }
        clock.advanceManual(to: 1.5)
        for (overlay, image) in zip(overlays, initial) {
            let current = try XCTUnwrap(overlay.contents)
            XCTAssertFalse(current as AnyObject === image)
        }
        try waitForEarlierRenders()
        rings[0].rasterSpace = p3
        try waitForEarlierRenders()
        clock.advanceManual(to: 1.75)
        XCTAssertEqual(try waitForImage(overlays[0]).alphaInfo, .last)

        let pausedView = LoomView(document: document, trust: .app)
        pausedView.setPlaybackActive(false)
        let paused = ring(60, in: pausedView)
        let stationary = try XCTUnwrap(paused.sublayers?.last)
        _ = try waitForImage(stationary)
        paused.rasterSpace = p3
        try waitForEarlierRenders()
        XCTAssertEqual(try waitForImage(stationary).alphaInfo, .last)
    }
}
#endif
