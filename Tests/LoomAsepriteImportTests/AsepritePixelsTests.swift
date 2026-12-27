import CLoomBridge
import XCTest
@testable import LoomAsepriteImport

final class LoomAsepritePixelsTests: XCTestCase {
    private var file: [UInt8] { makeMinimalAseprite(compressedBits: true, linked: false) }

    private func compressed(_ document: LoomAsepriteDocument) throws -> LoomAsepriteDocument.Cel {
        try XCTUnwrap(document.frames.flatMap(\.cels).first { $0.kind == .compressed })
    }

    func testTheSheetDoesNotAskForThePixelsOfTheCels() throws {
        let document = try LoomAseprite.parse(file)
        _ = try document.makeSpriteSheet(named: "a")
        _ = try document.compositedFrames()
        XCTAssertFalse(try compressed(document).held.isRead)
        XCTAssertFalse(try compressed(document).pixels.isEmpty)
        XCTAssertTrue(try compressed(document).held.isRead)
    }

    func testFramesAreTheSameAfterThePixelsWereRead() throws {
        let document = try LoomAseprite.parse(file)
        let frames = try document.compositedFrames()
        XCTAssertFalse(try compressed(document).pixels.isEmpty)
        XCTAssertEqual(try document.compositedFrames(), frames)
        XCTAssertEqual(try document.makeSpriteSheet(named: "a"), try LoomAseprite.parse(file).makeSpriteSheet(named: "a"))
    }

    func testWhatRustHoldsIsFreedWithTheLastDocument() throws {
        var document: LoomAsepriteDocument? = try LoomAseprite.parse(file)
        var copy = document
        let object = try XCTUnwrap(try compressed(XCTUnwrap(document)).held.rustObject)
        document = nil
        XCTAssertNil(document)
        XCTAssertFalse(try compressed(XCTUnwrap(copy)).pixels.isEmpty)
        copy = nil
        XCTAssertNil(copy)
        XCTAssertFalse(loom_bridge_free(object))
    }

    func testThreadsThatAskAtOnceGetTheSamePixels() throws {
        for _ in 0 ..< 50 {
            let cel = try compressed(LoomAseprite.parse(file))
            let expected = try compressed(LoomAseprite.parse(file)).pixels
            DispatchQueue.concurrentPerform(iterations: 8) { _ in XCTAssertEqual(cel.pixels, expected) }
        }
    }
}
