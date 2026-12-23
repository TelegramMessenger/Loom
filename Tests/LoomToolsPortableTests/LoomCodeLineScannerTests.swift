@testable import LoomTools
import XCTest

final class LoomCodeLineScannerTests: XCTestCase {
    func testColorTokenScannerCoversModifiersNamedColorAndHexLiterals() {
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: #"Text("Hi").color(.accent).background(.surface).fill(.red_1)"#),
            [.token("accent"), .token("surface"), .token("red_1")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: #"Rect().tint(  .blue ).border(1.5, .separator)"#),
            [.token("blue"), .token("separator")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: #"Style(color: .primaryText, other: mycolor : .secondary_2)"#),
            [.token("primaryText"), .token("secondary_2")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: ##"let a = "#FF00aa"; let b = "#12345678"; let bad = "#12345" "#1234567" "#GGGGGG""##),
            [.hex("#FF00aa"), .hex("#12345678")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: ##"Rect().background("#112233").fill(color: .accent)"##),
            [.hex("#112233"), .token("accent")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: ##"Rect().background("#112233", .accent)"##),
            [.token("accent")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: #"Rect().background(.first, .second)"#),
            [.token("first")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: #"Rect().background(12, 34).color(.a).fill(.b).tint(.c).border(.d)"#),
            [.token("a"), .token("b"), .token("c")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: "Rect().background(\n.accent)"),
            []
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: #"Text("plain").opacity(0.5).padding(.all)"#),
            []
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: #"Rect().color(._bad).color(.a1_B2)"#),
            [.token("a1_B2")]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.colorTokens(in: ##"foo.color: .accent; ""#FF00AA"""##),
            [.token("accent"), .hex("#FF00AA")]
        )
    }

    func testImageCallScannerCoversImageAndRowIconSyntax() {
        XCTAssertEqual(
            LoomCodeLineScanner.imageCalls(in: #"Image("star.fill") RowIcon(name: "sf:gear") Image("third")"#),
            ["star.fill", "sf:gear"]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.imageCalls(in: #"RowIcon (  "icon.chat" ) Image( name : "a/b.png" )"#),
            ["icon.chat", "a/b.png"]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.imageCalls(in: #"Image("") Image("bad\nline") Image("esc\"quote") Image(varName)"#),
            []
        )
        XCTAssertEqual(
            LoomCodeLineScanner.imageCalls(in: "Image(\"bad\nline\")"),
            []
        )
        XCTAssertEqual(
            LoomCodeLineScanner.imageCalls(in: #"Image(RowIcon("nested"))"#),
            ["nested"]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.imageCalls(in: #"CustomImage("ok") MyRowIcon("ok2")"#),
            ["ok", "ok2"]
        )
        XCTAssertEqual(
            LoomCodeLineScanner.imageCalls(in: "Image(\n  \"multi\")"),
            ["multi"]
        )
    }

    func testAUnicodeSpaceBeforeAnArgumentIsSkipped() {
        XCTAssertEqual(LoomCodeLineScanner.colorTokens(in: "Text(\"🐈\").color\u{2003}(\u{00A0}.accent)"), [.token("accent")])
        XCTAssertEqual(LoomCodeLineScanner.imageCalls(in: "Image\u{2003}(\u{00A0}\"star\")"), ["star"])
    }

    func testNothingIsFoundWithoutALimitOrText() {
        XCTAssertEqual(LoomCodeLineScanner.colorTokens(in: "", limit: 3), [])
        XCTAssertEqual(LoomCodeLineScanner.colorTokens(in: ".color(.accent)", limit: 0), [])
        XCTAssertEqual(LoomCodeLineScanner.imageCalls(in: "Image(\"star\")", limit: 0), [])
        XCTAssertEqual(LoomCodeLineScanner.imageCalls(in: "Image(\"a\") Image(\"b\")", limit: 1), ["a"])
    }
}
