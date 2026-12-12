import XCTest
@testable import LoomCompiler

final class SyntaxAPITests: XCTestCase {
    func testCanonicalSemicolonSeparatesTokensAndPreservesOffsets() throws {
        var lexer = Lexer("a\u{037E}b;c")
        let tokens = try lexer.tokens()
        XCTAssertEqual(tokens.map(\.kind), [.ident("a"), .ident("b"), .ident("c"), .eof])
        XCTAssertEqual(tokens.map(\.loc.offset), [0, 2, 4, 5])
    }

    func testLexerWhitespaceAndNumbersKeepUnicodeSemantics() throws {
        for value in 0 ... 127 {
            let character = Character(Unicode.Scalar(value)!)
            var lexer = Lexer("a\(character)b")
            let tokens = try? lexer.tokens()
            if character.isWhitespace || character == ";" {
                XCTAssertEqual(tokens?.map(\.kind), [.ident("a"), .ident("b"), .eof])
                XCTAssertEqual(tokens?[1].loc.offset, 2)
            } else {
                XCTAssertNotEqual(tokens?.map(\.kind), [.ident("a"), .ident("b"), .eof])
            }
        }
        var lexer = Lexer("a\u{A0}1_024.5\u{2003}70%\r\n\tb")
        let tokens = try lexer.tokens()
        XCTAssertEqual(tokens.map(\.kind), [.ident("a"), .number(1024.5, isInt: false), .string("70%"), .ident("b"), .eof])
        XCTAssertEqual(tokens[3].loc.column, 2)
        XCTAssertEqual(tokens[3].loc.line, 2)
        var number = Lexer("2٣")
        XCTAssertThrowsError(try number.tokens()) { error in
            XCTAssertEqual((error as? CompileError)?.message, "bad number 2٣")
        }
    }

    func testLexerPrefersLongerOperatorsAndKeepsSymbolLocations() throws {
        let symbols = ["...", "&&", "||", "=>", "==", "!=", "<=", ">=", "+=", "-=", "*=", "??", "?.", "->",
                       "{", "}", "(", ")", "[", "]", ",", ":", ".", "=", "+", "-", "*", "/", "%", "<", ">", "!", "?", "$"]
        let source = symbols.joined(separator: " ")
        var lexer = Lexer(source, offsetBase: 123)
        let tokens = try lexer.tokens()
        XCTAssertEqual(tokens.map(\.kind), symbols.map(TokenKind.symbol) + [.eof])
        var start = 0
        for (symbol, token) in zip(symbols, tokens) {
            XCTAssertEqual(token.loc.column, start + 1)
            XCTAssertEqual(token.loc.offset, 123 + start)
            XCTAssertEqual(token.end, 123 + start + symbol.utf16.count)
            start += symbol.utf16.count + 1
        }
        var adjacent = Lexer("....?....!====")
        XCTAssertEqual(try adjacent.tokens().map(\.kind), ["...", ".", "?.", "...", "!=", "==", "="].map(TokenKind.symbol) + [.eof])
    }

    func testLexerRecognizesASCIIAndUnicodeIdentifiers() throws {
        let names = ["@Mixed9", "_first", "Ångstrom₂", "cafe\u{301}_2", "京３", "allCAPS"]
        var lexer = Lexer(names.joined(separator: " "))
        XCTAssertEqual(try lexer.tokens().map(\.kind), names.map(TokenKind.ident) + [.eof])

        var separated = Lexer("9abc _tail+next")
        XCTAssertEqual(try separated.tokens().map(\.kind), [
            .number(9, isInt: true), .ident("abc"), .ident("_tail"), .symbol("+"), .ident("next"), .eof,
        ])
    }

    func testLexerKeepsUTF16OffsetsAndGraphemeColumnsAcrossLineEndings() throws {
        let source = "Text(\"e\u{301}👩🏽‍💻\")\r\nText(\"é\")\n\tText(\"β\")\rText(\"A\")"
        var lexer = Lexer(source)
        let tokens = try lexer.tokens()
        let calls = tokens.filter { $0.kind == .ident("Text") }
        XCTAssertEqual(calls.map(\.loc.line), [1, 2, 3, 3])
        XCTAssertEqual(calls.map(\.loc.column), [1, 1, 2, 12])

        let text = source as NSString
        let values = tokens.compactMap { token -> NSRange? in
            guard case .string = token.kind else { return nil }
            return NSRange(location: token.loc.offset, length: token.end - token.loc.offset)
        }
        XCTAssertEqual(values, ["\"e\u{301}👩🏽‍💻\"", "\"é\"", "\"β\"", "\"A\""].map { text.range(of: $0) })
    }

    func testComponentsParsesDeclarationsAndParameters() {
        let source = """
        component Header
        component Card(title, subtitle = "none", count: Int = 0) {
            VStack { Text(title) }
        }
        component Empty() {
            Spacer()
        }
        component   Spaced_Name2   (  first : String ,  second = 1 , , = ignored , : alsoIgnored , third ) {
            Text(first)
        }
        component Multiline
        (
            alpha,
            beta = 2
        ) {
            Text(alpha)
        }
        """

        XCTAssertEqual(LoomSyntax.components(source), [
            LoomComponentInfo(name: "Header", parameters: []),
            LoomComponentInfo(name: "Card", parameters: ["title", "subtitle", "count"]),
            LoomComponentInfo(name: "Empty", parameters: []),
            LoomComponentInfo(name: "Spaced_Name2", parameters: ["first", "second", "third"]),
            LoomComponentInfo(name: "Multiline", parameters: ["\n    alpha", "\n    beta"])
        ])
    }

    func testComponentsEdgeCases() {
        let source = """
        component BackToBack(x) component Second(y = 1)
        component _LeadingUnderscore(a: String = "x,y")
        component 1Invalid(a)
        mycomponent Prefixed(p)
        component Café1(ok)
        component UnclosedAtEOF(a, b
        """

        XCTAssertEqual(LoomSyntax.components(source), [
            LoomComponentInfo(name: "BackToBack", parameters: ["x"]),
            LoomComponentInfo(name: "Second", parameters: ["y"]),
            LoomComponentInfo(name: "_LeadingUnderscore", parameters: ["a", "y\""]),
            LoomComponentInfo(name: "Prefixed", parameters: ["p"]),
            LoomComponentInfo(name: "Café1", parameters: ["ok"]),
            LoomComponentInfo(name: "UnclosedAtEOF", parameters: [])
        ])

        XCTAssertEqual(LoomSyntax.components("component\nmycomponent Prefixed(p)"), [
            LoomComponentInfo(name: "mycomponent", parameters: [])
        ])
        XCTAssertEqual(LoomSyntax.components("component Span(a, b\ncomponent Inner(x)"), [
            LoomComponentInfo(name: "Span", parameters: ["a", "b\ncomponent Inner(x"])
        ])
        XCTAssertEqual(LoomSyntax.components(""), [])
        XCTAssertEqual(LoomSyntax.components("Text(\"component\")"), [])
        XCTAssertEqual(LoomSyntax.components("component\tTabbed\t(\ta\t=\t1\t)"), [
            LoomComponentInfo(name: "Tabbed", parameters: ["a"])
        ])
        XCTAssertEqual(LoomSyntax.components("component NextLine\n\n(a, b)"), [
            LoomComponentInfo(name: "NextLine", parameters: ["a", "b"])
        ])
        XCTAssertEqual(LoomSyntax.components("component LeadingSep(=bar,:baz, :skip,===, = skip2)"), [
            LoomComponentInfo(name: "LeadingSep", parameters: ["bar", "baz"])
        ])
        XCTAssertEqual(LoomSyntax.components("component Unclosed( component After"), [
            LoomComponentInfo(name: "Unclosed", parameters: []),
            LoomComponentInfo(name: "After", parameters: [])
        ])
    }

    func testStateSlotsParsesMultilineDeclarations() {
        let source = """
        state count = 0
          let title = "hello"
        \tvar _hidden2 = false
        Text("state ignored")
          state inline1 = 1 let inline2 = 2
        stateX notKeyword = 1
        state 1invalid = 2
        state
        nextLineName = 3
        state state = 4

          let afterBlank = 5
        var café_3 = 6
        """

        XCTAssertEqual(LoomSyntax.stateSlots(source), [
            "count",
            "title",
            "_hidden2",
            "inline1",
            "nextLineName",
            "state",
            "afterBlank",
            "café_3"
        ])
    }

    func testStateSlotsHandlesCRLFAndLeadingBlankLines() {
        let source = "\r\n\r\n  state first = 1\r\nfoo\r\n\tlet second = 2\rvar third = 3\n  var\t\tfourth = 4"
        XCTAssertEqual(LoomSyntax.stateSlots(source), ["first", "second", "third", "fourth"])
        XCTAssertEqual(LoomSyntax.stateSlots(""), [])
        XCTAssertEqual(LoomSyntax.stateSlots("   "), [])
        XCTAssertEqual(LoomSyntax.stateSlots("state\n1invalid\nlet recovered = 1"), ["recovered"])
    }

    func testDiagnosticRangesMatchCompilerLocationsAcrossLineEndings() throws {
        let lines = ["VStack {", #"  Text("👩🏽‍💻")"#, "  Text(unknownValue)", "}"]
        let sources = [lines.joined(separator: "\n"), lines.joined(separator: "\r\n"),
                       lines[0] + "\n" + lines[1] + "\r\n" + lines[2] + "\n" + lines[3]]
        for source in sources {
            let diagnostic = try XCTUnwrap(LoomSyntax.diagnose(source, prelude: nil, trust: .user))
            XCTAssertEqual(diagnostic.line, 3)
            XCTAssertEqual(diagnostic.column, 8)
            XCTAssertEqual(diagnostic.range, (source as NSString).range(of: "unknownValue"))
        }
        XCTAssertEqual(LoomSyntax.range("one\r\ntwo", line: 1, column: 99), NSRange(location: 3, length: 1))
    }

    func testRangeComputesUTF16OffsetsAndWordLength() {
        let source = "VStack {\n  Text(\"😀\", value123)\n}"
        XCTAssertEqual(LoomSyntax.range(source, line: 0, column: 1), NSRange(location: 0, length: 0))
        XCTAssertEqual(LoomSyntax.range(source, line: 1, column: 1), NSRange(location: 0, length: 6))
        XCTAssertEqual(LoomSyntax.range(source, line: 2, column: 3), NSRange(location: 11, length: 4))
        XCTAssertEqual(LoomSyntax.range(source, line: 2, column: 13), NSRange(location: 22, length: 8))
        XCTAssertEqual(LoomSyntax.range(source, line: 2, column: 99), NSRange(location: 31, length: 1))
    }

    func testDiagnosticsSelectCompleteIdentifiersAndUnexpectedGraphemes() throws {
        let values = ["missing_total", "_total", "@total", "cafe\u{301}_3", "🤔", "👩🏽‍💻", "value123"]
        for value in values {
            let source = "VStack {\r\n  Text(\"é👩🏽‍💻\"); Text(\(value))\r\n}"
            let diagnostic = try XCTUnwrap(LoomSyntax.diagnose(source, prelude: nil))
            XCTAssertEqual(diagnostic.line, 2)
            let expected = (source as NSString).range(of: value, options: .backwards)
            XCTAssertEqual(diagnostic.range, expected, value)
            XCTAssertEqual(LoomSyntax.diagnosticRanges(source, locations: [(1, 1), (diagnostic.line, diagnostic.column)]), [
                NSRange(location: 0, length: 6), expected,
            ], value)
        }
    }
}
