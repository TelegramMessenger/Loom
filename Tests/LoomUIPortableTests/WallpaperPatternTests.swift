import LoomCore
import XCTest
@testable import LoomUI

final class WallpaperPatternTests: XCTestCase {
    private final class Source: LoomImageSource {
        struct Load {
            let name: String
            let size: CGSize
            let scale: CGFloat
            let deliver: (LoomPixelImage?, Bool) -> Void
        }

        var loads: [Load] = []
        var cancelled: [Int] = []
        var ready: LoomPixelImage?

        func handles(_ name: String) -> Bool { true }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            let index = loads.count
            loads.append(Load(name: name, size: size, scale: scale, deliver: update))
            if let ready { update(ready, false) }
            return LoomImageRequest { [weak self] in self?.cancelled.append(index) }
        }
    }

    private let size = CGSize(width: 100, height: 200)
    private let args = LoomWallpaperPatternArgs(size: nil, tiled: true, blend: true, opacity: 0.5, fromBottom: true)

    private func image() throws -> LoomPixelImage {
        #if canImport(CoreGraphics)
        return try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        #else
        return try XCTUnwrap(LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: [UInt8](repeating: 0, count: 16)))
        #endif
    }

    func testAReadyPatternIsReturnedAtOnceAndLoadedOnce() throws {
        let source = Source(), pattern = LoomWallpaperPattern(), dots = try image()
        source.ready = dots
        var arrivals = 0
        for _ in 0 ..< 2 { XCTAssertTrue(pattern.load("dots", from: source, size: size, scale: 2) { arrivals += 1 } === dots) }
        XCTAssertEqual(arrivals, 0)
        XCTAssertEqual(source.loads.map(\.name), ["dots"])
        XCTAssertEqual(source.loads.first?.size, size)
        XCTAssertEqual(source.loads.first?.scale, 2)
        XCTAssertEqual(source.cancelled, [])
    }

    func testALatePatternAsksForARedrawAndAnOldOneIsIgnored() throws {
        let source = Source(), pattern = LoomWallpaperPattern(), dots = try image(), waves = try image()
        var arrivals: [String] = []
        XCTAssertNil(pattern.load("dots", from: source, size: size, scale: 2) { arrivals.append("dots") })
        pattern.args = args
        XCTAssertNil(pattern.load("waves", from: source, size: size, scale: 2) { arrivals.append("waves") })
        XCTAssertNil(pattern.args)
        XCTAssertEqual(source.cancelled, [0])
        source.loads[0].deliver(dots, false)
        XCTAssertNil(pattern.image)
        source.loads[1].deliver(waves, false)
        XCTAssertTrue(pattern.image === waves)
        XCTAssertEqual(arrivals, ["waves"])
    }

    func testDroppingAPatternCancelsItAndForgetsHowItWasDrawn() throws {
        let source = Source(), pattern = LoomWallpaperPattern(), dots = try image()
        pattern.drop()
        XCTAssertNil(pattern.load("dots", from: source, size: size, scale: 2) { XCTFail() })
        pattern.args = args
        pattern.drop()
        XCTAssertEqual(pattern.name, "")
        XCTAssertNil(pattern.args)
        XCTAssertEqual(source.cancelled, [0])
        source.loads[0].deliver(dots, false)
        XCTAssertNil(pattern.image)
        XCTAssertNil(pattern.load("dots", from: source, size: size, scale: 2) {})
        XCTAssertEqual(source.loads.count, 2)
    }

    func testAPatternThatGoesAwayCancelsItsRequest() {
        let source = Source()
        do {
            let pattern = LoomWallpaperPattern()
            XCTAssertNil(pattern.load("dots", from: source, size: size, scale: 2) {})
            XCTAssertEqual(source.cancelled, [])
        }
        XCTAssertEqual(source.cancelled, [0])
    }
}
