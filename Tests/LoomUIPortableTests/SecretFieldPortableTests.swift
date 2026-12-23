import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class SecretFieldPortableTests: XCTestCase {
    private final class Holder: LoomSecretHolder {
        var secretText = ""
        var submitted: [String] = []

        func setSecretText(_ text: String) { secretText = text }
        func submitSecretText() { submitted.append(secretText) }
    }

    private final class TextHost: LoomSecretTextHost {
        var stringValue = ""
        var frame = CGRect.zero
        var bounds: CGRect { frame }
        var isHidden = false
        var childHosts: [LoomHost] { [] }
        func removeFromSuperview() {}
    }

    func testAnUnattachedFieldHoldsNothing() {
        let field = LoomSecretField()
        field.set("1234")
        field.submit()
        XCTAssertFalse(field.isAttached)
        XCTAssertEqual(field.text, "")
        XCTAssertFalse(field.focus())
    }

    func testTheFieldReadsWritesAndSubmitsThroughItsHolder() {
        let field = LoomSecretField(), holder = Holder()
        var attached = 0, focused = 0
        field.onAttach = { attached += 1 }
        field.attach(holder) { focused += 1; return focused > 1 }
        XCTAssertEqual(attached, 1)
        XCTAssertTrue(field.isAttached(holder))
        field.set("1234")
        XCTAssertEqual(field.text, "1234")
        field.submit()
        field.clear()
        XCTAssertEqual(holder.secretText, "")
        XCTAssertEqual(holder.submitted, ["1234"])
        XCTAssertFalse(field.focus())
        XCTAssertTrue(field.focus())
    }

    func testOnlyTheCurrentHolderCanDetachAndADeadOneIsForgotten() {
        let field = LoomSecretField(), first = Holder()
        var second: Holder? = Holder()
        field.attach(first) { true }
        field.attach(second!) { true }
        field.detach(first)
        field.set("99")
        XCTAssertEqual(second?.secretText, "99")
        XCTAssertEqual(first.secretText, "")
        second = nil
        XCTAssertFalse(field.isAttached)
        XCTAssertEqual(field.text, "")
        XCTAssertFalse(field.focus())
        field.attach(first) { true }
        field.detach(first)
        XCTAssertFalse(field.isAttached)
        XCTAssertFalse(field.focus())
    }

    func testAHostTextFieldSubmitsWhatItShows() {
        let host = TextHost()
        var submitted: [String] = []
        let input = LoomFieldSecretInput(field: host) { submitted.append($0) }
        input.setSecretText("pa55")
        XCTAssertEqual(host.stringValue, "pa55")
        host.stringValue += "!"
        XCTAssertEqual(input.secretText, "pa55!")
        input.submitSecretText()
        XCTAssertEqual(submitted, ["pa55!"])
    }
}
