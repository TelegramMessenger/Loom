#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class MultilineSecretFieldTests: XCTestCase {
    func testAMultilineSecretFieldEditsInAMultilineEditorAndKeepsItsTextWhenReshaped() throws {
        let host = try LoomHost("""
        state lines = 3
        VStack(spacing: 0) {
            TextField("Recovery phrase").secretField("phrase").lineLimit(lines).frame(width: 200).id("phrase")
            Spacer()
        }
        """)
        let secret = LoomSecretField()
        host.view.bindSecretField("phrase", secret)
        let element = try XCTUnwrap(host.view.element(id: "phrase"))
        let editor = try XCTUnwrap(host.view.textField(for: element) as? LoomMultilineEditor)
        XCTAssertTrue(editor.superview === host.view)
        XCTAssertTrue(host.view.multilineFields.contains(ObjectIdentifier(element)))
        editor.text = "one two"
        host.view.textViewDidChange(editor)
        XCTAssertEqual(secret.text, "one two")
        host.view.runtime.set("lines", .int(1))
        host.view.updateNow()
        let field = try XCTUnwrap(host.view.textField(for: element) as? UITextField)
        XCTAssertNil(editor.superview)
        XCTAssertFalse(host.view.multilineFields.contains(ObjectIdentifier(element)))
        XCTAssertEqual(field.text, "one two")
        XCTAssertEqual(secret.text, "one two")
        secret.set("three four")
        XCTAssertEqual(field.text, "three four")
        XCTAssertTrue(secret.isAttached)
    }
}
#endif
