#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class CodeFieldTests: XCTestCase {
    private static let login = """
    state code = ""
    state submits = 0
    VStack { CodeField(count: 4, code: $code).onTap { submits += 1 }.id("code") }
    """

    private func codeField(_ host: LoomHost) throws -> LoomCodeFieldView {
        try XCTUnwrap(host.view.descendants.compactMap { $0 as? LoomCodeFieldView }.first)
    }

    private func focused(_ host: LoomHost) throws -> LoomCodeFieldView {
        host.window.makeKeyAndVisible()
        let field = try codeField(host)
        XCTAssertTrue(field.becomeFirstResponder())
        return field
    }

    private func code(_ host: LoomHost) -> String? {
        host.view.updateNow()
        return host.view.runtime.value(of: "code")?.asString
    }

    func testTheCodeFieldAsksForAOneTimeCodeKeyboard() throws {
        let host = try LoomHost(Self.login)
        let field: UIKeyInput = try codeField(host)
        XCTAssertEqual(field.keyboardType, .numberPad)
        XCTAssertEqual(field.textContentType, .oneTimeCode)
        XCTAssertFalse(field.hasText)
    }

    func testTypedDigitsUpdateTheDocument() throws {
        let host = try LoomHost(Self.login)
        let field = try focused(host)
        XCTAssertTrue(host.view.focusesCodeField)
        field.insertText("4")
        field.insertText("2")
        XCTAssertEqual(code(host), "42")
        XCTAssertTrue(field.hasText)
        field.insertText("x")
        XCTAssertEqual(code(host), "42")
        field.deleteBackward()
        XCTAssertEqual(code(host), "42")
        field.deleteBackward()
        XCTAssertEqual(code(host), "4")
        field.insertText("7")
        XCTAssertEqual(code(host), "7")
        field.insertText("1")
        field.insertText("9")
        field.insertText("3")
        XCTAssertEqual(code(host), "7193")
        XCTAssertEqual(host.view.runtime.value(of: "submits")?.asInt, 1)
    }

    func testOnlyDecimalDigitsAreTyped() throws {
        let host = try LoomHost(Self.login)
        let field = try focused(host)
        for numeral in ["十", "万", "一", "²"] { field.insertText(numeral) }
        XCTAssertEqual(code(host), "")
        XCTAssertFalse(field.hasText)
        field.insertText("٣")
        XCTAssertEqual(code(host), "3")
    }

    func testAPasteSkipsTextWhoseNumeralsAreNotDigits() throws {
        let host = try LoomHost(Self.login)
        let field = try focused(host)
        field.insertPasted(["十二三四", "一二三四"])
        XCTAssertEqual(code(host), "")
        field.insertPasted(["十二三四", "٤٢١٧"])
        XCTAssertEqual(code(host), "4217")
    }

    func testAnAutofilledCodeFillsEveryCellAndSubmits() throws {
        let host = try LoomHost(Self.login)
        let field = try focused(host)
        field.insertText("8051")
        XCTAssertEqual(code(host), "8051")
        XCTAssertEqual(host.view.runtime.value(of: "submits")?.asInt, 1)
        field.insertText("\n")
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "submits")?.asInt, 2)
    }

    func testAnAutofilledCodeLongerThanTheFieldIsRejected() throws {
        let host = try LoomHost(Self.login)
        let field = try focused(host)
        field.insertText("805193")
        host.view.updateNow()
        XCTAssertEqual(code(host), "")
        XCTAssertEqual(host.view.runtime.value(of: "submits")?.asInt, 0)
    }

    func testASecretCodeStaysOutOfTheDocument() throws {
        let host = try LoomHost("""
        state lengths = []
        VStack { CodeField(count: 4).secretField("otp").onChange { lengths = lengths + [newValue.length] }.id("code") }
        """)
        let secret = LoomSecretField()
        var submitted: [String] = []
        secret.onSubmit = { submitted.append($0) }
        host.view.bindSecretField("otp", secret)
        let field = try focused(host)
        field.insertText("1")
        field.insertText("2")
        host.view.updateNow()
        XCTAssertEqual(secret.text, "12")
        XCTAssertEqual(host.view.runtime.value(of: "lengths"), .list([.int(1), .int(2)]))
        field.insertText("3")
        field.insertText("4")
        XCTAssertEqual(submitted, ["1234"])
    }

    func testASecretTextFieldIsSecureEntry() throws {
        let host = try LoomHost("""
        state submits = 0
        VStack { TextField("Password").secretField("password").secure().onTap { submits += 1 }.frame(width: 200, height: 30) }
        """)
        let secret = LoomSecretField()
        var submitted: [String] = []
        secret.onSubmit = { submitted.append($0) }
        host.view.bindSecretField("password", secret)
        let field = try XCTUnwrap(host.view.descendants.compactMap { $0 as? UITextField }.first)
        XCTAssertTrue(field.isSecureTextEntry)
        XCTAssertEqual(field.actions(forTarget: host.view, forControlEvent: .editingChanged), [NSStringFromSelector(#selector(LoomView.fieldEdited(_:)))])
        field.text = "hunter2"
        host.view.fieldEdited(field)
        XCTAssertEqual(secret.text, "hunter2")
        XCTAssertFalse(host.view.textFieldShouldReturn(field))
        host.view.updateNow()
        XCTAssertEqual(submitted, ["hunter2"])
        XCTAssertEqual(host.view.runtime.value(of: "submits")?.asInt, 1)
    }
}
#endif
