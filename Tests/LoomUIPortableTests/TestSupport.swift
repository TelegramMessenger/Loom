import Foundation
import LoomCompiler
import LoomGeometry
import XCTest
@testable import LoomCore
@testable import LoomNavigation
@testable import LoomUI

class TintedArtwork: LoomHostedArtwork {
    let tint: LoomColor
    var playback: [Bool] = []

    init(_ tint: LoomColor) {
        self.tint = tint
        super.init()
    }

    override func playbackChanged() { playback.append(isPlayable) }
}

class FixedShaper: LoomTextShaper {
    func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
        (0 ..< text.utf16.count).map { index in
            let unit = (text as NSString).character(at: index)
            return LoomGlyphCluster(range: NSRange(location: index, length: 1), advance: 10, rightToLeft: (0x0590 ... 0x08FF).contains(unit))
        }
    }
}

func image() throws -> LoomPixelImage {
    #if canImport(CoreGraphics)
    return try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    #else
    return try XCTUnwrap(LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: [UInt8](repeating: 0, count: 16)))
    #endif
}

class PlainHostLayer: LoomHostLayer {
    var frame = CGRect.zero
    var bounds = CGRect.zero
    var isHidden = false
    func removeFromSuperlayer() {}
}

class Picture {}

class PlainShaper: LoomTextShaper {
    func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
        text.utf16.indices.enumerated().map { LoomGlyphCluster(range: NSRange(location: $0.offset, length: 1), advance: 10 + style.kern) }
    }
}

func root<Result>(_ source: String, _ read: (Element) throws -> Result) throws -> Result {
    let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
    return try withExtendedLifetime(runtime) { try read(XCTUnwrap(runtime.root)) }
}

class Item {}

#if LOOM_PORTABLE
func view(_ source: String) throws -> LoomView {
    LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
}

func numbers(_ keys: [Int]) -> Value { .list(keys.map { .int($0) }) }

class HeldMotionTestCase: XCTestCase {
    var now = 0.0

    override func setUp() {
        super.setUp()
        now = max(LoomHostClock.now, LoomHostMotion.latest)
        LoomHostMotion.now = { [unowned self] in now }
    }

    override func tearDown() {
        pass(1000)
        LoomHostMotion.now = { LoomHostClock.now }
        super.tearDown()
    }

    func pass(_ seconds: Double) {
        now += seconds
        LoomHostMotion.advance(to: now)
    }
}
#endif

extension XCTestCase {
    func awaitMain(after seconds: Double? = nil) {
        let turned = expectation(description: "main queue")
        if let seconds { DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { turned.fulfill() } } else { DispatchQueue.main.async { turned.fulfill() } }
        wait(for: [turned], timeout: 10)
    }
}
