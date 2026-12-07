#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class AccessibilityTraitsTests: XCTestCase {
    private func flatten(_ items: [Any]?) -> [NSObject] {
        (items ?? []).compactMap { $0 as? NSObject }.flatMap { [$0] + flatten($0.accessibilityElements) }
    }

    private func element(_ host: LoomHost, id: String) throws -> LoomAccessibilityElement {
        let target = try XCTUnwrap(host.view.element(id: id), "no element \(id)")
        let all = flatten(host.view.accessibilityElements).compactMap { $0 as? LoomAccessibilityElement }
        return try XCTUnwrap(all.first { $0.element === target && !$0.scrollArea }, "no ax element \(id)")
    }

    func testTraitsDefaultUnchangedWhenRawProviderIsNil() throws {
        let host = try LoomHost("""
        VStack(spacing: 4) {
            Text("Heading").id("heading")
            Button("Action") {}.id("action")
            VStack { Rect().frame(width: 40, height: 40) }.id("group").accessibility(label: "Card", role: "group")
        }
        """, trust: .app)
        XCTAssertNil(host.view.accessibilityHooks)
        XCTAssertNil(host.view.accessibilityTraitsRaw)
        XCTAssertEqual(try element(host, id: "heading").accessibilityTraits, .staticText)
        XCTAssertEqual(try element(host, id: "action").accessibilityTraits, .button)
        XCTAssertEqual(try element(host, id: "group").accessibilityTraits, [])
    }

    func testAccessibilityTraitsRawOverridesAndFallsBack() throws {
        let host = try LoomHost("""
        VStack(spacing: 4) {
            Button("Empty") {}.id("empty")
            VStack { Rect().frame(width: 40, height: 40) }.id("media").accessibility(label: "Clip", role: "group")
            Button("Fallback") {}.id("fallback")
        }
        """, trust: .app)
        let empty = try XCTUnwrap(host.view.element(id: "empty"))
        let media = try XCTUnwrap(host.view.element(id: "media"))

        host.view.accessibilityTraitsRaw = { candidate in
            if candidate === empty { return UIAccessibilityTraits([]).rawValue }
            if candidate === media { return UIAccessibilityTraits([.image, .startsMediaSession]).rawValue }
            return nil
        }

        XCTAssertEqual(try element(host, id: "empty").accessibilityTraits, [])
        XCTAssertEqual(try element(host, id: "media").accessibilityTraits, [.image, .startsMediaSession])
        XCTAssertEqual(try element(host, id: "fallback").accessibilityTraits, .button)

        host.view.accessibilityTraitsRaw = nil
        XCTAssertEqual(try element(host, id: "empty").accessibilityTraits, .button)
        XCTAssertEqual(try element(host, id: "media").accessibilityTraits, [])
    }

    func testAccessibilityVerbatimModifierPreservesStringsAndMatchingValue() throws {
        let host = try LoomHost("""
        state verbatim = false
        VStack(spacing: 4) {
            VStack { Rect().frame(width: 100, height: 30) }.id("defaultCard").accessibility(label: "Next →", role: "group", value: "\\nCaption\\n12:00\\n")
            VStack { Rect().frame(width: 100, height: 30) }.id("verbatimCard").accessibility(label: "Next →", role: "group", value: "\\nCaption\\n12:00\\n").accessibilityVerbatim()
            VStack { Rect().frame(width: 100, height: 30) }.id("sameDefault").accessibility(label: "Exact", role: "group", value: "Exact")
            VStack { Rect().frame(width: 100, height: 30) }.id("sameVerbatim").accessibility(label: "Exact", role: "group", value: "Exact", verbatim: verbatim)
            Text("Plain").accessibilityVerbatim().id("plain")
        }
        """, trust: .app)

        XCTAssertNil(host.view.accessibilityHooks)
        XCTAssertEqual(try element(host, id: "defaultCard").accessibilityLabel, "Next")
        XCTAssertEqual(try element(host, id: "defaultCard").accessibilityValue, "Caption\n12:00")
        XCTAssertEqual(try element(host, id: "verbatimCard").accessibilityLabel, "Next →")
        XCTAssertEqual(try element(host, id: "verbatimCard").accessibilityValue, "\nCaption\n12:00\n")
        XCTAssertNil(try element(host, id: "sameDefault").accessibilityValue)
        XCTAssertNil(try element(host, id: "sameVerbatim").accessibilityValue)
        XCTAssertNil(try element(host, id: "plain").accessibilityValue)

        host.view.runtime.set("verbatim", .bool(true))
        host.view.updateNow()
        XCTAssertEqual(try element(host, id: "sameVerbatim").accessibilityValue, "Exact")
        XCTAssertNil(try element(host, id: "plain").accessibilityValue)
    }

    func testAccessibilityDuplicatePrefixDefaultAndOptOut() throws {
        let host = try LoomHost("""
        VStack(spacing: 4) {
            Text("Header")
            VStack { Text("Item") }.id("a").accessibility(label: "Item", role: "button")
            VStack { Text("Item") }.id("b").accessibility(label: "Item", role: "button")
        }
        """, trust: .app)
        XCTAssertNil(host.view.accessibilityHooks)
        XCTAssertTrue(host.view.accessibilityDuplicatePrefix)
        XCTAssertEqual(try element(host, id: "a").accessibilityLabel, "Header, Item")
        XCTAssertEqual(try element(host, id: "b").accessibilityLabel, "Item")

        host.view.accessibilityDuplicatePrefix = false
        XCTAssertEqual(try element(host, id: "a").accessibilityLabel, "Item")
        XCTAssertEqual(try element(host, id: "b").accessibilityLabel, "Item")
    }

    func testAutomaticShowMenuActionDefaultAndOptOut() throws {
        let host = try LoomHost("""
        VStack {
            Rect().frame(width: 120, height: 40).id("row").onTap {}.onMenu { emit("menu") }.accessibilityLabel("Row").accessibilityAction("Open") { emit("open") }
        }
        """, trust: .app)
        XCTAssertNil(host.view.accessibilityHooks)
        XCTAssertTrue(host.view.automaticShowMenuAction)
        let defaultNames = (try element(host, id: "row").accessibilityCustomActions ?? []).map(\.name)
        XCTAssertEqual(defaultNames, ["Open", "Show Menu"])

        host.view.automaticShowMenuAction = false
        let optOutNames = (try element(host, id: "row").accessibilityCustomActions ?? []).map(\.name)
        XCTAssertEqual(optOutNames, ["Open"])
    }

    func testPostsStructuralLayoutChangeDefaultAndOptOut() throws {
        let host = try LoomHost("""
        state showExtra = false
        VStack(spacing: 4) {
            Text("First")
            if showExtra { Text("Second") }
        }
        """, trust: .app)
        _ = host.view.accessibilityElements
        var posts = 0
        host.view.onStructuralLayoutChangePost = { posts += 1 }
        XCTAssertTrue(host.view.postsStructuralLayoutChange)

        host.view.runtime.set("showExtra", .bool(true))
        host.view.updateNow()
        XCTAssertEqual(posts, 1)

        host.view.postsStructuralLayoutChange = false
        host.view.runtime.set("showExtra", .bool(false))
        host.view.updateNow()
        XCTAssertEqual(posts, 1)
    }

    func testAccessibilityExposureBandDefaultAndOptIn() throws {
        let host = try LoomHost("""
        ScrollView {
            VStack(spacing: 0) {
                VStack { Text("R0") }.frame(width: 200, height: 50).id("r0").accessibility(label: "R0", role: "group")
                VStack { Text("R1") }.frame(width: 200, height: 50).id("r1").accessibility(label: "R1", role: "group")
                VStack { Text("R2") }.frame(width: 200, height: 50).id("r2").accessibility(label: "R2", role: "group")
                VStack { Text("R3") }.frame(width: 200, height: 50).id("r3").accessibility(label: "R3", role: "group")
                VStack { Text("R4") }.frame(width: 200, height: 50).id("r4").accessibility(label: "R4", role: "group")
                VStack { Text("R5") }.frame(width: 200, height: 50).id("r5").accessibility(label: "R5", role: "group")
                VStack { Text("R6") }.frame(width: 200, height: 50).id("r6").accessibility(label: "R6", role: "group")
            }
        }
        """, size: CGSize(width: 200, height: 100), trust: .app)
        let scroll = try XCTUnwrap(host.view.firstScroll())
        host.view.scroll(scroll, by: 25)

        XCTAssertNil(host.view.accessibilityHooks)
        XCTAssertNil(host.view.accessibilityExposureBand)
        let defaultRows = flatten(host.view.accessibilityElements).compactMap { $0 as? LoomAccessibilityElement }.filter { !$0.scrollArea }
        XCTAssertEqual(defaultRows.compactMap { $0.accessibilityLabel }, ["R0", "R1", "R2", "R3", "R4", "R5", "R6"])
        XCTAssertEqual(try element(host, id: "r0").accessibilityFrame.height, 25, accuracy: 0.5)
        XCTAssertEqual(try element(host, id: "r3").accessibilityFrame, .zero)

        host.view.accessibilityExposureBand = 60
        let bandRows = flatten(host.view.accessibilityElements).compactMap { $0 as? LoomAccessibilityElement }.filter { !$0.scrollArea }
        XCTAssertEqual(bandRows.compactMap { $0.accessibilityLabel }, ["R0", "R1", "R2", "R3"])
        XCTAssertEqual(try element(host, id: "r0").accessibilityFrame.height, 50, accuracy: 0.5)
        XCTAssertEqual(try element(host, id: "r3").accessibilityFrame.height, 50, accuracy: 0.5)
    }
}
#endif
