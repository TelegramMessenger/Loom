#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class PasteboardTransferTests: XCTestCase {
    private let telegramText = PlatformPasteboardType("TelegramTextPboardType")
    private let marks: [Format] = [.concealed, .named("CanIncludeInClipboardHistory"), .named("CanUploadToCloudClipboard")]

    private func board(_ owner: ClipboardOwner) -> PlatformPasteboard { WindowsPlatform(owner).pasteboard }

    func testFormattedTextTelegramTextAndPlainTextShareOneOffer() {
        let owner = FakeOwner(), writer = board(owner), reader = board(owner)
        let html = "<b>Grüße</b> <a href=\"https://example.org/\">東京</a>", rtf = Data(#"{\rtf1\ansi {\b Gr\u252?\u223?e}}"#.utf8), payload = Data([0, 0xff, 0, 1])
        writer.declareTypes([.html, .rtf, .string, telegramText])
        XCTAssertNil(writer.availableType(from: [.html, .rtf, telegramText]))
        XCTAssertTrue(writer.setData(payload, forType: telegramText))
        XCTAssertTrue(writer.setString(html, forType: .html))
        XCTAssertTrue(writer.setData(rtf, forType: .rtf))
        XCTAssertTrue(writer.setString("Grüße 東京 👋", forType: .string))
        XCTAssertEqual(owner.published, [.telegramText, .named("HTML Format"), .named("Rich Text Format"), .text])
        XCTAssertEqual(owner.offers[.named("Rich Text Format")], Array(rtf) + [0])
        XCTAssertEqual(owner.offers[.named("HTML Format")], Array(WindowsClipboardCodec.encodeHTML(html)) + [0])
        XCTAssertEqual(reader.availableType(from: [.rtfd, .rtf, .html]), .rtf)
        XCTAssertEqual(reader.string(forType: .html), html)
        XCTAssertEqual(reader.data(forType: .rtf), rtf)
        owner.offers[.named("Rich Text Format")] = Array(rtf) + [0, 0, 0]
        XCTAssertEqual(reader.data(forType: .rtf), rtf)
        XCTAssertEqual(reader.data(forType: telegramText), payload)
        XCTAssertEqual(reader.string(forType: .string), "Grüße 東京 👋")
        XCTAssertTrue(reader.copy("Another app"))
        XCTAssertFalse(writer.setData(payload, forType: telegramText))
        XCTAssertEqual(writer.types, [.string])
        XCTAssertNil(writer.data(forType: telegramText))
    }

    func testACopyMadeWhileOursWaitsForTheClipboardIsKept() {
        let owner = FakeOwner(), board = WindowsPlatform(owner).pasteboard, theirs = FakeOwner()
        XCTAssertTrue(Clipboard(theirs).copy("theirs"))
        XCTAssertTrue(board.copy("ours"))
        for part in [PlatformPasteboardType.html, .concealed] {
            let closes = owner.closes
            owner.contention = owner.opens + 1
            owner.onOpen = {
                owner.onOpen = nil
                owner.offers = theirs.offers
                owner.sequence &+= 1
            }
            XCTAssertFalse(board.setString("ours", forType: part))
            XCTAssertEqual(owner.closes, closes + 1)
            XCTAssertEqual(board.types, [.string])
            XCTAssertEqual(board.string(forType: .string), "theirs")
            XCTAssertTrue(board.copy("ours"))
        }
        XCTAssertEqual(board.string(forType: .string), "ours")
    }

    func testAConcealedCopyCarriesItsMarksBeforeTheText() {
        for text in ["private", ""] {
            let owner = FakeOwner(), writer = board(owner)
            writer.declareTypes([.string, .concealed])
            XCTAssertEqual(owner.published, marks)
            XCTAssertTrue(writer.setString(text, forType: .string))
            XCTAssertTrue(writer.setString(text, forType: .concealed))
            XCTAssertEqual(owner.published, marks + [.text, .named("org.nspasteboard.ConcealedType")])
            XCTAssertEqual(owner.offers[.concealed], [0])
            XCTAssertEqual(owner.offers[marks[1]], [0, 0, 0, 0])
            XCTAssertEqual(owner.offers[marks[2]], [0, 0, 0, 0])
            XCTAssertEqual(board(owner).availableType(from: [.concealed]), .concealed)
            XCTAssertTrue(writer.copy("public"))
            XCTAssertEqual(owner.published, [.text])
        }
    }

    func testAnOfferWithoutItsMarksIsNeverPublished() {
        let owner = FakeOwner(), writer = board(owner)
        for mark in marks {
            XCTAssertTrue(writer.copy("open"))
            owner.fail = mark
            writer.declareTypes([.string, .concealed])
            XCTAssertFalse(writer.setString("private", forType: .string))
            XCTAssertTrue(owner.offers.isEmpty)
            owner.fail = nil
            XCTAssertTrue(writer.setString("private", forType: .string))
            XCTAssertEqual(owner.published, marks + [.text])
        }
        owner.contention = .max
        writer.declareTypes([.string, .concealed])
        owner.contention = 0
        XCTAssertTrue(writer.setString("private", forType: .string))
        XCTAssertEqual(owner.published, marks + [.text])
    }

    func testACopyThatFailsHalfwayLeavesNothingBehind() {
        let owner = FakeOwner(), writer = board(owner)
        writer.declareTypes([.html, .string])
        XCTAssertTrue(writer.setString("<b>a</b>", forType: .html))
        owner.fail = .text
        XCTAssertFalse(writer.setString("a", forType: .string))
        XCTAssertTrue(owner.offers.isEmpty)
        XCTAssertEqual(owner.opens, owner.closes)
    }

    func testALinkIsOfferedAsPlainTextUntilTheCopyHasItsOwn() {
        let owner = FakeOwner(), writer = board(owner), link = "https://example.org/?x=1#c"
        XCTAssertTrue(writer.setString(link, forType: .url))
        XCTAssertEqual(owner.published, [.url, .text])
        XCTAssertEqual(board(owner).string(forType: .string), link)
        XCTAssertTrue(writer.setString("Example", forType: .string))
        XCTAssertEqual(board(owner).string(forType: .string), "Example")
        XCTAssertEqual(board(owner).string(forType: .url), link)
        owner.offers[.text] = nil
        XCTAssertEqual(board(owner).types, [.url, .string])
        XCTAssertEqual(board(owner).string(forType: .string), link)
    }

    func testListingTypesReadsNothingAndKnowsNamesInAnyCase() {
        let owner = FakeOwner(), reader = board(owner), message = PlatformPasteboardType("TelegramRichTextMessagePboardType")
        owner.offers = [.named("Png"): [1], .named("HTML format"): [1], .named(message.rawValue): [1], .files: [1], .named("Ole Private Data"): [1]]
        XCTAssertEqual(Set(reader.types), [.png, .html, message, .fileNames, .fileURL, PlatformPasteboardType("Ole Private Data")])
        XCTAssertTrue(reader.canReadImage)
        XCTAssertFalse(reader.hasString)
        XCTAssertEqual(owner.reads, 0)
        XCTAssertEqual(owner.opens, 0)
    }

    func testPictureFormatsKeepTheirPriorityAndTransparency() throws {
        let owner = FakeOwner(), reader = board(owner), transport = ClipboardTransport(Clipboard(owner))
        let flat = try XCTUnwrap(WindowsClipboardCodec.encodeDIB(width: 1, height: 1, premultipliedRGBA: Data([255, 127, 127, 255])))
        let alpha = try XCTUnwrap(PlatformPNG.encode(width: 1, height: 1, premultipliedRGBA: [128, 0, 0, 128]))
        let opaque = try XCTUnwrap(PlatformPNG.encode(width: 1, height: 1, premultipliedRGBA: [255, 127, 127, 255]))
        func bitmapV5(size: UInt32 = 124, width: UInt32 = 1, height: UInt32 = .max) -> [UInt8] {
            let words: [UInt32] = [size, width, height, 0x0020_0001, 3, 4, 0, 0, 0, 0, 0x00ff_0000, 0x0000_ff00, 0x0000_00ff, 0xff00_0000]
            return words.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } }
                + Array(repeating: 0, count: 68) + [0, 0, 255, 128]
        }
        owner.offers = [.bitmapV5: bitmapV5()]
        XCTAssertEqual(reader.availableType(from: [.png]), .png, "A CF_DIBV5-only picture is discoverable")
        XCTAssertEqual(reader.data(forType: .png), alpha, "CF_DIBV5 keeps its alpha")
        owner.offers[.bitmap] = Array(flat)
        XCTAssertEqual(reader.data(forType: .png), alpha, "CF_DIBV5 keeps its alpha")
        for made: [Format] in [[.bitmap, .deviceBitmap, .bitmapV5], [.deviceBitmap, .bitmap, .bitmapV5]] {
            owner.order = made
            XCTAssertEqual(reader.data(forType: .png), opaque, "Windows made this CF_DIBV5 from the flat picture")
        }
        for own: [Format] in [[.bitmapV5, .deviceBitmap, .bitmap], [.bitmap, .bitmapV5, .deviceBitmap], [.deviceBitmap, .bitmapV5, .bitmap]] {
            owner.order = own
            XCTAssertEqual(reader.data(forType: .png), alpha, "The program offered this CF_DIBV5 itself")
        }
        owner.order = nil
        owner.offers[.png] = Array(opaque)
        XCTAssertEqual(reader.data(forType: .png), opaque, "PNG wins over CF_DIBV5")
        let encoded = Data([0xff, 0, 0xab])
        owner.offers[.png] = Array(encoded)
        XCTAssertEqual(reader.data(forType: .png), encoded)
        owner.offers[.png] = nil
        for malformed in [bitmapV5(size: 40), bitmapV5(height: 0x8000_0000), bitmapV5(width: 0x7fff_ffff, height: 0x7fff_ffff)] {
            owner.offers[.bitmapV5] = malformed
            XCTAssertNil(transport.read(.dibV5))
            XCTAssertEqual(reader.data(forType: .png), opaque, "CF_DIB remains the fallback for malformed CF_DIBV5")
        }
        owner.offers = [.bitmap: Array(encoded)]
        XCTAssertNil(reader.data(forType: .png))
    }

    func testABlockOverItsLimitIsNotCopied() {
        let owner = FakeOwner(), reader = board(owner)
        let limits: [(PlatformPasteboardType, Format, Int)] = [
            (.string, .text, 4 << 20), (.html, .named("HTML Format"), 4 << 20), (.rtf, .named("Rich Text Format"), 4 << 20), (.fileURL, .files, 4 << 20),
            (telegramText, .telegramText, 4 << 20), (.url, .url, 128 << 10), (.png, .png, 64 << 20), (.pdf, .named("Portable Document Format"), 64 << 20),
            (.png, .bitmapV5, 64 << 20),
        ]
        for (type, format, limit) in limits {
            XCTAssertEqual(format.limit, limit)
            owner.offers = [format: [0x41, 0]]
            owner.reportedSize = limit + 1
            XCTAssertNil(reader.data(forType: type), type.rawValue)
        }
        XCTAssertEqual(owner.reads, 0)
        XCTAssertEqual(Format.png.limit, WindowsClipboardCodec.maxPayloadBytes)
        XCTAssertEqual(Format.bitmap.limit, WindowsClipboardCodec.maxPayloadBytes)
        owner.reportedSize = nil
        XCTAssertTrue(reader.copy("before"))
        XCTAssertFalse(reader.setString(String(repeating: "a", count: 2 << 20), forType: .string))
        XCTAssertEqual(reader.string(forType: .string), "before")
    }

    func testAnswersOfAnotherCopyAreDropped() {
        let owner = FakeOwner(), reader = board(owner)
        XCTAssertTrue(reader.copy("first"))
        owner.onRead = { [weak owner] in owner?.sequence &+= 1 }
        XCTAssertNil(reader.string(forType: .string))
        XCTAssertEqual(owner.opens, owner.closes)
    }
}
#endif
