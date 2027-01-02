#if canImport(AppKit)
#if DEBUG
import AppKit
import Foundation
import LoomTools
import LoomUI
import XCTest

final class MockupImageAdmissionTests: XCTestCase {
    func testEditingThePictureChangesTheIdentityAndReloads() throws {
        let directory = try temporaryFolder()
        let fixture = directory.appendingPathComponent("sample.png")
        let images = LoomMockupImages(folder: LoomMockupFolder(directory: directory), fallback: nil)
        let name = "mockup:sample.png"

        func read(side: Int) -> CGImage? {
            var result: CGImage?
            let request = images.loadImage(name, size: CGSize(width: side, height: side), scale: 2) { image, animated in
                result = image
                XCTAssertFalse(animated)
            }
            XCTAssertNil(request)
            return result
        }

        var firstPNG = try png(width: 8)
        var replacementPNG = try png(width: 12)
        let byteCount = max(firstPNG.count, replacementPNG.count)
        firstPNG.append(Data(repeating: 0, count: byteCount - firstPNG.count))
        replacementPNG.append(Data(repeating: 0, count: byteCount - replacementPNG.count))

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func write(_ data: Data) throws {
            try data.write(to: fixture)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: fixture.path)
        }

        try write(firstPNG)
        let identity = images.contentIdentity(name)
        XCTAssertNotEqual(identity, name)
        XCTAssertEqual(try XCTUnwrap(read(side: 16)).width, 8)

        // A rewrite with the same length and modification date must still change what the pipeline
        // caches the picture by, so an open mockup shows the new picture without a re-open.
        try write(replacementPNG)
        XCTAssertNotEqual(images.contentIdentity(name), identity)
        XCTAssertEqual(try XCTUnwrap(read(side: 64)).width, 12)

        try write(firstPNG)
        XCTAssertNotEqual(images.contentIdentity(name), identity)
        XCTAssertEqual(read(side: 64)?.width, 8)

        try FileManager.default.removeItem(at: fixture)
        XCTAssertEqual(images.contentIdentity(name), name)
        XCTAssertNil(read(side: 16))
    }

    private func png(width: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: 8))
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    func testOnlyAnImageOfTheFallbackCanBeReady() throws {
        let fallback = LoomSnapshotImages()
        let image = try XCTUnwrap(NSBitmapImageRep(data: png(width: 8))?.cgImage)
        fallback.set(image, for: "photo:1")
        fallback.set(image, for: "mockup:sample.png")
        let images = LoomMockupImages(folder: LoomMockupFolder(directory: FileManager.default.temporaryDirectory), fallback: fallback)
        let ready = ["photo:1", "photo:2", "mockup:sample.png"].map {
            images.hasReadyImage($0, size: CGSize(width: 8, height: 8), scale: 2, options: LoomImageOptions())
        }
        XCTAssertEqual(ready, [true, false, false])
    }

    func testImageUsesTheInjectedDecoderAndPropagatesCancellation() throws {
        let directory = try temporaryFolder()
        let fixture = directory.appendingPathComponent("sample.png")
        try Data([0xff]).write(to: fixture)
        var decoded: URL?
        var cancelled = false
        let images = LoomMockupImages(folder: LoomMockupFolder(directory: directory), fallback: nil) { url, update in
            decoded = url
            update(nil, false)
            return LoomImageRequest { cancelled = true }
        }
        var replies = 0
        let request = try XCTUnwrap(images.loadImage("mockup:sample.png", size: CGSize(width: 16, height: 16), scale: 1) { image, more in
            XCTAssertNil(image)
            XCTAssertFalse(more)
            replies += 1
        })
        XCTAssertEqual(decoded?.standardizedFileURL, fixture.standardizedFileURL)
        XCTAssertEqual(replies, 1)
        request.cancel()
        XCTAssertTrue(cancelled)
    }
}
#endif
#endif
