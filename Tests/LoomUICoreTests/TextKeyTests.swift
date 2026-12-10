import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUICore

final class TextKeyTests: XCTestCase {
    private func identity(generation: UInt64 = 1, smooth: Bool = false) -> HostTextIdentity {
        HostTextIdentity(id: "scope/a", generation: generation, paletteIdentity: 7, filterID: nil, smooth: smooth, font: FontSpec())
    }

    func testHostIdentitiesCompareByTheirFields() {
        XCTAssertEqual(identity(), identity())
        XCTAssertEqual(identity().hashValue, identity().hashValue)
        XCTAssertNotEqual(identity(), identity(generation: 2))
        XCTAssertNotEqual(identity(), identity(smooth: true))
        XCTAssertTrue(identity().matchesRegistration(id: "scope/a", generation: 1, paletteIdentity: 7, filterID: nil))
        XCTAssertFalse(identity().matchesRegistration(id: "scope/a", generation: 1, paletteIdentity: 8, filterID: nil))
    }

    func testKeysWithEqualHostsFindEachOther() {
        var a = TextKey(text: "", font: FontSpec(), lineLimit: 0, align: .start, strike: false, underline: false)
        var b = a
        a.host = identity()
        b.host = identity()
        var boxes: [TextKey: Int] = [a: 1]
        XCTAssertEqual(boxes[b], 1)
        b.host = identity(generation: 2)
        XCTAssertNil(boxes[b])
        boxes[b] = 2
        XCTAssertEqual(boxes.count, 2)
    }

    func testKeysThatHashAlikeStillDifferInEveryField() {
        let plain = TextKey(text: "a", font: FontSpec(), lineLimit: 1, align: .start, strike: false, underline: false)
        var struck = plain
        struck.strike = true
        XCTAssertEqual(plain.hashValue, struck.hashValue)
        XCTAssertNotEqual(plain, struck)
        XCTAssertTrue(TextKey(text: "a", font: FontSpec(), lineLimit: 1, align: .start, strike: false, underline: false, truncation: 2).truncates)
        XCTAssertFalse(TextKey(text: "a", font: FontSpec(), lineLimit: 1, align: .start, strike: false, underline: false, truncation: TextKey.balance).truncates)
    }

    private func elements(_ source: String) throws -> [String: Element] {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        var found: [String: Element] = [:]
        runtime.root.forEachDescendant { if !$0.style.id.isEmpty { found[$0.style.id] = $0 } }
        return found
    }

    func testKeysFromElementsCarryTheirTextStyle() throws {
        let e = try elements("""
        VStack {
            Text("Plain").lineLimit(2).textAlign(.center).strikethrough().id("plain")
            Text("Hello").font(.title).id("titled")
        }
        """)
        let plain = try XCTUnwrap(e["plain"])
        let key = TextKey(plain, style: plain.style, text: plain.style.rawText)
        XCTAssertEqual(key.text, "Plain")
        XCTAssertEqual(key.lineLimit, 2)
        XCTAssertEqual(key.align, .center)
        XCTAssertTrue(key.strike)
        XCTAssertNil(key.ink)
        XCTAssertFalse(key.secret)
        XCTAssertEqual(TextKey(plain, style: plain.style, text: "Other").text, "Other")
        let titled = try XCTUnwrap(e["titled"])
        XCTAssertEqual(TextKey(titled, style: titled.style, text: "Hello").font, titled.effectiveFont)
        XCTAssertNotEqual(TextKey(titled, style: titled.style, text: "Hello"), TextKey(plain, style: plain.style, text: "Hello"))
    }

    func testMarkdownKeysTakeAnInkOnlyWhenTheyNeedOne() throws {
        let e = try elements("""
        VStack {
            Text("[link](https://telegram.org)").markdown().id("link")
            Text("[link](https://telegram.org)").markdown().foreground("#ff0000").id("red")
            Text("no links").markdown().id("none")
            Text("rich").markdown(.rich).id("rich")
        }
        """)
        func ink(_ id: String) throws -> ColorRef? {
            let element = try XCTUnwrap(e[id])
            return TextKey(element, style: element.style, text: element.style.rawText).ink
        }
        XCTAssertEqual(try ink("link"), .token("text"))
        XCTAssertEqual(try ink("red"), try XCTUnwrap(e["red"]).effectiveForeground)
        XCTAssertNotNil(try ink("red"))
        XCTAssertNotEqual(try ink("red"), .token("text"))
        XCTAssertNil(try ink("none"))
        XCTAssertEqual(try ink("rich"), .token("text"))
    }

    func testSecretKeysCarryOnlyTheLayout() throws {
        let e = try elements("""
        VStack {
            Text("shown").lineLimit(1).strikethrough().secretText("phrase.0").id("secret")
        }
        """)
        let element = try XCTUnwrap(e["secret"])
        let key = TextKey(secret: "hidden words", element, style: element.style)
        XCTAssertEqual(key.text, "hidden words")
        XCTAssertTrue(key.secret)
        XCTAssertEqual(key.lineLimit, 1)
        XCTAssertTrue(key.strike)
        XCTAssertEqual(key.markdown, "")
        XCTAssertNil(key.ink)
    }

    func testHostIDIsTheOneSpanRecordsHost() {
        XCTAssertEqual(TextKey.hostID(.list([.record(["host": .string("chat/m1"), "gen": .int(42)])])), "chat/m1")
        XCTAssertNil(TextKey.hostID(.list([.record(["host": .string("")])])))
        XCTAssertNil(TextKey.hostID(.list([.record(["text": .string("plain")])])))
        XCTAssertNil(TextKey.hostID(.list([.record(["host": .string("a")]), .record(["host": .string("b")])])))
        XCTAssertNil(TextKey.hostID(.string("chat/m1")))
        XCTAssertNil(TextKey.hostID(.null))
    }

    func testHostFallbackDropsTheHostAndKeepsTheText() {
        var key = TextKey(text: "", font: FontSpec(), lineLimit: 1, align: .start, strike: false, underline: false,
                          spans: .list([.record(["host": .string("chat/m1"), "gen": .int(42), "text": .string("Fallback")])]))
        key.host = identity()
        let fallback = key.hostFallbackKey
        XCTAssertEqual(fallback.spans, .list([.record(["text": .string("Fallback")])]))
        XCTAssertNil(fallback.host)
        XCTAssertTrue(fallback.hostFallback)
        XCTAssertFalse(key.hostFallback)
        XCTAssertEqual(fallback.lineLimit, 1)
        XCTAssertNil(TextKey.hostID(fallback.spans))
    }
}
