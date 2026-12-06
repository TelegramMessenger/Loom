import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class StyledTextTests: XCTestCase {
    private var courier: LoomDirectWriteFont { LoomDirectWriteFont(name: "Courier New", size: 10)! }
    private let red = LoomCGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let blue = LoomCGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    private func texts(_ text: LoomStyledText) -> [String] {
        text.runs.map(\.text)
    }

    func testTheBaseAttributesTakeTheContextInk() {
        var attributes = LoomTextAttributes(font: courier)
        XCTAssertEqual(attributes.style.ink, .context)
        XCTAssertNil(attributes.style.inkIndex)
        attributes.strike()
        attributes.underline()
        attributes.legacyStrike(courier)
        attributes.ink(2, red)
        XCTAssertEqual(attributes.style.ink, .color(red))
        XCTAssertEqual(attributes.style.inkIndex, 2)
        XCTAssertTrue(attributes.style.strike)
        XCTAssertTrue(attributes.style.underline)
        XCTAssertEqual(attributes.style.legacyStrike ?? 0, courier.capHeight, accuracy: 0.001)
    }

    func testARangeOperationSplitsRunsAndEqualNeighboursJoin() {
        let builder = LoomStyledTextBuilder("hello world", LoomTextAttributes(font: courier))
        XCTAssertEqual(builder.length, 11)
        builder.strike(NSRange(location: 2, length: 3))
        XCTAssertEqual(texts(builder.text), ["he", "llo", " world"])
        XCTAssertTrue(builder.text.hasStrike)
        builder.strike(NSRange(location: 0, length: 2))
        builder.strike(NSRange(location: 5, length: 6))
        XCTAssertEqual(texts(builder.text), ["hello world"])
        builder.underline(NSRange(location: 9, length: 10))
        XCTAssertEqual(texts(builder.text), ["hello wor", "ld"])
        builder.underline(NSRange(location: 4, length: 0))
        builder.underline(NSRange(location: 20, length: 2))
        XCTAssertEqual(texts(builder.text), ["hello wor", "ld"])
        XCTAssertEqual(builder.text.string, "hello world")
        XCTAssertFalse(LoomStyledText("abc", LoomTextAttributes(font: courier)).hasStrike)
    }

    func testAContextRunKeepsTheContextInkUnderAColourOrHiding() {
        let builder = LoomStyledTextBuilder("abcdef", LoomTextAttributes(font: courier))
        builder.setInk(1, red, in: NSRange(location: 0, length: 2))
        builder.hide(NSRange(location: 2, length: 2))
        let runs = builder.text.runs
        XCTAssertEqual(runs.map(\.text), ["ab", "cdef"])
        XCTAssertEqual(runs.map(\.style.ink), [.context, .context])
        XCTAssertEqual(runs.map(\.style.inkIndex), [1, nil])
    }

    func testTheBaseInkReplacesTheContextAndThenRangesTakeTheirOwn() {
        let builder = LoomStyledTextBuilder("abcdef", LoomTextAttributes(font: courier))
        builder.hide(NSRange(location: 0, length: 1))
        builder.setBaseInk(0, blue)
        builder.setInk(3, red, in: NSRange(location: 1, length: 2))
        builder.hide(NSRange(location: 4, length: 2))
        let runs = builder.text.runs
        XCTAssertEqual(runs.map(\.text), ["a", "bc", "d", "ef"])
        XCTAssertEqual(runs.map(\.style.ink), [.color(blue), .color(red), .color(blue), .color(.clear)])
        XCTAssertEqual(runs.map(\.style.inkIndex), [0, 3, 0, nil])
    }

    func testTheInkNearAnIndexLooksBackThenForward() {
        let builder = LoomStyledTextBuilder("abcdefgh", LoomTextAttributes(font: courier))
        XCTAssertEqual(builder.text.ink(near: 3), 0)
        builder.setInk(4, red, in: NSRange(location: 5, length: 2))
        XCTAssertEqual(builder.text.ink(near: 0), 4)
        XCTAssertEqual(builder.text.ink(near: 7), 4)
        builder.setInk(2, blue, in: NSRange(location: 1, length: 1))
        XCTAssertEqual(builder.text.ink(near: 0), 2)
        XCTAssertEqual(builder.text.ink(near: 4), 2)
        XCTAssertEqual(builder.text.ink(near: 5), 4)
        XCTAssertEqual(builder.text.ink(near: 100), 4)
        XCTAssertEqual(LoomStyledText("", LoomTextAttributes(font: courier)).ink(near: 0), 0)
    }

    func testKernFollowsEveryCharacterAsInCoreText() {
        let builder = LoomStyledTextBuilder("abc", LoomTextAttributes(font: courier))
        let plain = builder.width(of: NSRange(location: 0, length: 3))
        builder.setKern(3, in: NSRange(location: 0, length: 3))
        XCTAssertEqual(builder.kern(at: 1), 3)
        XCTAssertEqual(builder.width(of: NSRange(location: 0, length: 3)), plain + 9, accuracy: 0.01)
        XCTAssertEqual(LoomTextShaper.line(builder.text).width, 27.003, accuracy: 0.01)
        let spaced = LoomStyledTextBuilder("ab ", LoomTextAttributes(font: courier))
        spaced.setKern(3, in: NSRange(location: 0, length: 3))
        let line = LoomTextShaper.line(spaced.text)
        XCTAssertEqual(line.width, 27.003, accuracy: 0.01)
        XCTAssertEqual(line.trailingWhitespaceWidth, 9.001, accuracy: 0.01)
    }

    func testTheWidthOfARangeKeepsItsStyles() {
        let builder = LoomStyledTextBuilder("aaaa", LoomTextAttributes(font: courier))
        builder.setFont(LoomDirectWriteFont(name: "Courier New", size: 20)!, in: NSRange(location: 2, length: 2))
        XCTAssertEqual(builder.width(of: NSRange(location: 0, length: 2)), 12.002, accuracy: 0.01)
        XCTAssertEqual(builder.width(of: NSRange(location: 1, length: 2)), 18.003, accuracy: 0.01)
        XCTAssertEqual(builder.width(of: NSRange(location: 3, length: 5)), 12.002, accuracy: 0.01)
        XCTAssertEqual(builder.width(of: NSRange(location: 4, length: 1)), 0)
        XCTAssertEqual(builder.kern(at: 2), 0)
    }

    func testTheShaperTakesStyledText() {
        let builder = LoomStyledTextBuilder("hello world foo bar", LoomTextAttributes(font: courier))
        builder.setInk(1, red, in: NSRange(location: 6, length: 5))
        let shaper = LoomTextShaper(builder.text)
        XCTAssertEqual(shaper.breakCount(from: 0, width: 36), 6)
        XCTAssertEqual(shaper.line(from: 6, count: 6).width, 36.006, accuracy: 0.01)
    }
}
