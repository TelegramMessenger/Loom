import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class ImageHandoffTests: XCTestCase {
    private func key(_ name: String = "photo", _ side: CGFloat = 40, corner: CGFloat = 0, blur: CGFloat = 0, tint: UInt64? = nil) -> LoomSourceImageKey {
        LoomSourceImageKey(name: name, width: side, height: side, scale: 2, options: LoomImageOptions(radius: corner, blur: blur), tint: tint)
    }

    func testTheLastPictureOfANameIsTakenAtAnySize() {
        var handoff = LoomImageHandoff<String>()
        XCTAssertTrue(handoff.isEmpty)
        handoff.leave("small", key: key(), identity: "photo")
        XCTAssertFalse(handoff.isEmpty)
        XCTAssertEqual(handoff.contents(for: key(), identity: "photo"), "small")
        XCTAssertEqual(handoff.contents(for: key("photo", 60), identity: "photo"), "small")
        XCTAssertNil(handoff.contents(for: key("other"), identity: "other"))
        handoff.removeAll()
        XCTAssertTrue(handoff.isEmpty)
        XCTAssertNil(handoff.contents(for: key(), identity: "photo"))
    }

    func testTheExactSizeIsPreferredWhenTwoSizesLeft() {
        var handoff = LoomImageHandoff<String>()
        handoff.leave("small", key: key(), identity: "photo")
        handoff.leave("large", key: key("photo", 60), identity: "photo")
        XCTAssertEqual(handoff.contents(for: key(), identity: "photo"), "small")
        XCTAssertEqual(handoff.contents(for: key("photo", 60), identity: "photo"), "large")
        XCTAssertEqual(handoff.contents(for: key("photo", 80), identity: "photo"), "large")
        XCTAssertNil(handoff.otherSize(of: key(), identity: "photo"))
        XCTAssertNil(handoff.otherSize(of: key("photo", 60), identity: "photo"))
        XCTAssertEqual(handoff.otherSize(of: key("photo", 80), identity: "photo")?.contents, "large")
        XCTAssertEqual(handoff.otherSize(of: key("photo", 80), identity: "photo")?.key, key("photo", 60))
        handoff.removeAll()
        handoff.leave("huge", key: key("photo", 90), identity: "photo")
        XCTAssertEqual(handoff.contents(for: key(), identity: "photo"), "huge")
    }

    func testAPictureLeftAgainAtItsSizeReplacesTheOldOne() {
        var handoff = LoomImageHandoff<String>()
        handoff.leave("first", key: key(), identity: "photo")
        handoff.leave("second", key: key(), identity: "photo")
        XCTAssertEqual(handoff.contents(for: key(), identity: "photo"), "second")
        XCTAssertEqual(handoff.otherSize(of: key("photo", 60), identity: "photo")?.contents, "second")
    }

    func testAliasesOfOneContentShareItWhateverTheirCorners() {
        var handoff = LoomImageHandoff<String>()
        handoff.leave("avatar", key: key("peer:1", corner: 20), identity: "face")
        XCTAssertEqual(handoff.contents(for: key("peer:1:large", corner: 8), identity: "face"), "avatar")
        XCTAssertNil(handoff.contents(for: key("face", corner: 20), identity: "face"))
        XCTAssertNil(handoff.contents(for: key("peer:1", corner: 20, tint: 7), identity: "face"))
        XCTAssertNil(handoff.otherSize(of: key("peer:1:large", 60, corner: 20), identity: "face"))
        handoff.leave("plain", key: key("photo", corner: 20), identity: "photo")
        XCTAssertNil(handoff.contents(for: key("photo", corner: 8), identity: "photo"))
        XCTAssertNil(handoff.contents(for: key("photo", corner: 20, tint: 7), identity: "photo"))
    }

    func testABlurredPictureNeverStartsFromAClearOne() {
        var handoff = LoomImageHandoff<String>()
        handoff.leave("clear", key: key("peer:1"), identity: "face")
        XCTAssertNil(handoff.contents(for: key("peer:1", blur: 8), identity: "face"))
        handoff.leave("blurred", key: key("peer:1", blur: 8), identity: "face")
        XCTAssertEqual(handoff.contents(for: key("peer:1", 60, blur: 4), identity: "face"), "blurred")
        XCTAssertEqual(handoff.contents(for: key("peer:1"), identity: "face"), "clear")
        XCTAssertEqual(handoff.contents(for: key("peer:1", 60), identity: "face"), "blurred")
    }
}
