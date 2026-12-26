import Foundation
import XCTest
@testable import LoomWireBytes

final class JSONScannerTests: XCTestCase {
    func testBOMWhitespaceAndLiterals() {
        let bom: [UInt8] = [0xef, 0xbb, 0xbf]
        var skipped = LoomJSONScanner(bom + Array(" \t\r\ntrue".utf8), skipBOM: true)
        XCTAssertEqual(skipped.cursor, 3)
        skipped.skipWhitespace()
        XCTAssertTrue(skipped.takeTrue())
        XCTAssertTrue(skipped.isAtEnd)

        var kept = LoomJSONScanner(bom + Array("true".utf8), skipBOM: false)
        XCTAssertEqual(kept.cursor, 0)
        XCTAssertFalse(kept.takeTrue())

        var doubleBOM = LoomJSONScanner(bom + bom + Array("null".utf8), skipBOM: true)
        XCTAssertEqual(doubleBOM.cursor, 3)
        doubleBOM.skipWhitespace()
        XCTAssertEqual(doubleBOM.byte, 0xef)
        XCTAssertFalse(doubleBOM.takeNull())

        let truncatedBOM = LoomJSONScanner([0xef, 0xbb], skipBOM: true)
        XCTAssertEqual(truncatedBOM.cursor, 0)

        var keywords = LoomJSONScanner(Array("null false true".utf8))
        XCTAssertFalse(keywords.takeTrue())
        XCTAssertEqual(keywords.cursor, 0)
        XCTAssertTrue(keywords.takeNull())
        keywords.skipWhitespace()
        XCTAssertTrue(keywords.takeFalse())
        keywords.skipWhitespace()
        XCTAssertTrue(keywords.takeTrue())
        XCTAssertTrue(keywords.isAtEnd)

        for partial in ["nul", "tru", "fals", "True", "FALSE", "NULL"] {
            var scanner = LoomJSONScanner(Array(partial.utf8))
            XCTAssertFalse(scanner.takeNull(), partial)
            XCTAssertFalse(scanner.takeTrue(), partial)
            XCTAssertFalse(scanner.takeFalse(), partial)
            XCTAssertEqual(scanner.cursor, 0, partial)
        }

        var control = LoomJSONScanner([0x0b, 0x20])
        control.skipWhitespace()
        XCTAssertEqual(control.cursor, 0)
    }

    func testMemberSeparatorSkipsWhitespaceOnBothSides() {
        var scanner = LoomJSONScanner(Array(" \t: \r\ntrue false".utf8))
        XCTAssertTrue(scanner.consumeMemberSeparator())
        XCTAssertTrue(scanner.takeTrue())
        XCTAssertFalse(scanner.consumeMemberSeparator())
        XCTAssertTrue(scanner.takeFalse())
    }

    func testValueStartChecksDepthBeforeConsumingTheOpener() {
        var scanner = LoomJSONScanner(Array("[ \tfalse]".utf8))
        guard case .invalid = scanner.readValueStart(allowContainers: false, numbers: .exact) else { return XCTFail() }
        XCTAssertEqual(scanner.cursor, 0)
        guard case .array = scanner.readValueStart(allowContainers: true, numbers: .exact) else { return XCTFail() }
        guard case .bool(false) = scanner.readValueStart(allowContainers: false, numbers: .exact) else { return XCTFail() }
        XCTAssertTrue(scanner.take(93))
    }

    func testContainerDelimitersAndSkipBytes() {
        var strict = LoomJSONScanner(Array(" , ]".utf8))
        XCTAssertEqual(strict.consumeContainerEnd(93, allowTrailingComma: false), false)
        XCTAssertEqual(strict.byte, 93)

        var trailing = LoomJSONScanner(Array(" , ]".utf8))
        XCTAssertEqual(trailing.consumeContainerEnd(93, allowTrailingComma: true), true)
        XCTAssertTrue(trailing.isAtEnd)

        var nextElement = LoomJSONScanner(Array(", 2".utf8))
        XCTAssertEqual(nextElement.consumeContainerEnd(93, allowTrailingComma: true), false)
        XCTAssertEqual(nextElement.byte, UInt8(ascii: "2"))

        var invalid = LoomJSONScanner(Array(" x".utf8))
        XCTAssertNil(invalid.consumeContainerEnd(125, allowTrailingComma: true))

        var keys = LoomJSONScanner(Array(#""id""id""ix""#.utf8))
        let firstRange = 0..<4
        keys.advance(4)
        XCTAssertTrue(keys.skipBytes(firstRange))
        XCTAssertEqual(keys.cursor, 8)
        XCTAssertFalse(keys.skipBytes(firstRange))
        XCTAssertEqual(keys.cursor, 8)
        keys.advance(2)
        XCTAssertFalse(keys.skipBytes(firstRange))
    }

    func testStringsEscapesSurrogatesAndUTF8Validation() {
        let valid: [(String, String)] = [
            (#""""#, ""),
            (#""plain""#, "plain"),
            (#""Привет 漢字 é e\u0301 📨""#, "Привет 漢字 é e\u{301} 📨"),
            (#""\"\\\/\b\f\n\r\t""#, "\"\\/\u{8}\u{c}\n\r\t"),
            (#""\u0000\u0041\u00e9\u00E9\u0438\u20AC""#, "\0Aééи€"),
            (#""\uD800\uDC00\ud83d\udce8\uDBFF\uDFFF""#, "\u{10000}📨\u{10FFFF}"),
            (#""mix\nПривет\t漢字\u0021end""#, "mix\nПривет\t漢字!end"),
            (#""\u007f\u0080\u07ff\u0800\ud7ff\ue000\uffff""#, "\u{7f}\u{80}\u{7ff}\u{800}\u{d7ff}\u{e000}\u{ffff}")
        ]
        var reuse = LoomJSONScanner(Array(valid.map(\.0).joined().utf8))
        for (raw, expected) in valid {
            var single = LoomJSONScanner(Array(raw.utf8))
            XCTAssertEqual(single.readString(), expected, raw)
            XCTAssertTrue(single.isAtEnd, raw)
            XCTAssertEqual(reuse.readString(), expected, raw)
        }
        XCTAssertTrue(reuse.isAtEnd)

        let rawBOM = [UInt8](arrayLiteral: 34, 0xef, 0xbb, 0xbf, 97, 34)
        var rawKeep = LoomJSONScanner(rawBOM)
        XCTAssertEqual(rawKeep.readString(rejectLeadingBOM: false), "\u{feff}a")
        var rawReject = LoomJSONScanner(rawBOM)
        XCTAssertNil(rawReject.readString(rejectLeadingBOM: true))

        let escapedBOM = Array(#""\ufeffa""#.utf8)
        var escapedKeep = LoomJSONScanner(escapedBOM)
        XCTAssertEqual(escapedKeep.readString(rejectLeadingBOM: false), "\u{feff}a")
        var escapedReject = LoomJSONScanner(escapedBOM)
        XCTAssertNil(escapedReject.readString(rejectLeadingBOM: true))

        var midBOM = LoomJSONScanner(Array(#""a\ufeffb""#.utf8))
        XCTAssertEqual(midBOM.readString(rejectLeadingBOM: true), "a\u{feff}b")

        let invalidStrings: [[UInt8]] = [
            Array("plain".utf8),
            Array(#""unclosed"#.utf8),
            Array(#""\""#.utf8),
            Array(#""\x""#.utf8),
            Array(#""\u12""#.utf8),
            Array(#""\u12g4""#.utf8),
            Array(#""\u12G4""#.utf8),
            Array(#""\ud800""#.utf8),
            Array(#""\ud83d\n""#.utf8),
            Array(#""\ud83d\u0041""#.utf8),
            Array(#""\ud83d\ud800""#.utf8),
            Array(#""\udc00""#.utf8),
            Array(#""\udfff""#.utf8),
            [34, 0x00, 34],
            [34, 0x1f, 34],
            [34, 92, 110, 0x0a, 34],
            [34, 0x80, 34],
            [34, 0xc0, 0xaf, 34],
            [34, 0xc1, 0xbf, 34],
            [34, 0xe0, 0x80, 0xaf, 34],
            [34, 0xed, 0xa0, 0x80, 34],
            [34, 0xf0, 0x80, 0x80, 0xaf, 34],
            [34, 0xf4, 0x90, 0x80, 0x80, 34],
            [34, 0xf5, 0x80, 0x80, 0x80, 34],
            [34, 0xff, 34],
            [34, 0xc2, 34],
            [34, 0xe2, 0x82, 34],
            [34, 0xf0, 0x9f, 0x98, 34],
            [34, 92, 110, 0xff, 34],
            [34, 92, 110, 0xed, 0xa0, 0x80, 34]
        ]
        for bytes in invalidStrings {
            var scanner = LoomJSONScanner(bytes)
            XCTAssertNil(scanner.readString(), "\(bytes)")
        }
    }

    func testNumbersAcrossModesAndBoundaries() throws {
        func read(_ token: String, mode: LoomJSONScanner.NumberMode) -> LoomJSONNumber? {
            var scanner = LoomJSONScanner(Array(token.utf8))
            guard let value = scanner.readNumber(mode: mode), scanner.isAtEnd else { return nil }
            return value
        }

        XCTAssertEqual(read("0", mode: .exact), .int(0))
        XCTAssertEqual(read("-0", mode: .exact), .int(0))
        XCTAssertEqual(read("9223372036854775807", mode: .exact), .int(.max))
        XCTAssertEqual(read("-9223372036854775808", mode: .exact), .int(.min))
        XCTAssertEqual(read("18446744073709551615", mode: .exact), .double(Double("18446744073709551615")!))

        guard case let .double(negZero)? = read("-0.0", mode: .exact) else { return XCTFail("expected -0.0") }
        XCTAssertEqual(negZero.bitPattern, (-0.0 as Double).bitPattern)
        XCTAssertEqual(read("-0.0", mode: .exactIntegers), .int(0))
        XCTAssertEqual(read("-0.0", mode: .safeIntegers), .int(0))
        XCTAssertEqual(read("-0e5", mode: .exactIntegers), .int(0))
        XCTAssertEqual(read("-0e5", mode: .safeIntegers), .int(0))

        XCTAssertEqual(read("1e15", mode: .exact), .double(1e15))
        XCTAssertEqual(read("1e15", mode: .exactIntegers), .int(1_000_000_000_000_000))
        XCTAssertEqual(read("1e15", mode: .safeIntegers), .int(1_000_000_000_000_000))
        XCTAssertEqual(read("1e16", mode: .exact), .double(1e16))
        XCTAssertEqual(read("1e16", mode: .exactIntegers), .int(10_000_000_000_000_000))
        XCTAssertEqual(read("1e16", mode: .safeIntegers), .double(1e16))

        XCTAssertEqual(read("9223372036854775807.0", mode: .exactIntegers), .int(.max))
        XCTAssertEqual(read("-9223372036854775808.0", mode: .exactIntegers), .int(.min))
        XCTAssertEqual(read("18446744073709551610e-1", mode: .exactIntegers), .int(1_844_674_407_370_955_161))
        XCTAssertEqual(read("9223372036854775807.0", mode: .safeIntegers), .double(9223372036854775807.0))

        let bitExact = [
            "0.0", "-0.0", "0.1", "0.25", "1e22", "1e-22", "1e23", "1e-23", "9007199254740992.0", "9007199254740993.0",
            "0.000000000000000001", "0.00000000000000000001", "1.7976931348623157e308", "5e-324", "1e-400", "1e-99999999", "0e999"
        ]
        for token in bitExact {
            let expected = try XCTUnwrap(Double(token))
            guard case let .double(actual)? = read(token, mode: .exact) else {
                XCTFail(token)
                continue
            }
            XCTAssertEqual(actual.bitPattern, expected.bitPattern, token)
        }

        for broken in ["", "-", "+1", "01", "-01", "00", ".5", "-.5", "1.", "1.e2", "1e", "1e+", "1e-", "1e400", "1e999", "-1e99999999"] {
            XCTAssertNil(read(broken, mode: .exact), broken)
            XCTAssertNil(read(broken, mode: .exactIntegers), broken)
            XCTAssertNil(read(broken, mode: .safeIntegers), broken)
        }
    }

    func testWireU64AndTextSliceHelpers() {
        let bytes: [UInt8] = [0xaa, 0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff]
        XCTAssertEqual(LoomWireBytes.u64(bytes, at: 1), 0x0102_0304_0506_0708)
        XCTAssertEqual(LoomWireBytes.u64(bytes, at: 9), UInt64.max)

        let ascii = Array("xxhelloyy".utf8)
        XCTAssertEqual(LoomWireBytes.text(ascii[2..<7]), "hello")
        let bomText: [UInt8] = [0x00, 0xef, 0xbb, 0xbf, 0x68, 0x69, 0x00]
        XCTAssertEqual(LoomWireBytes.text(bomText[1..<6]), "\u{feff}hi")
        let replacement: [UInt8] = [0x01, 0xef, 0xbf, 0xbd, 0x02]
        XCTAssertEqual(LoomWireBytes.text(replacement[1..<4]), "\u{fffd}")
        let invalid: [UInt8] = [0x01, 0xef, 0xbb, 0xbf, 0x80, 0x02]
        XCTAssertNil(LoomWireBytes.text(invalid[1..<5]))
    }
}
