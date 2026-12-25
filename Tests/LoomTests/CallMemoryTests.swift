import LoomCompiler
@testable import LoomCore
import XCTest

final class CallMemoryTests: XCTestCase {
    private final class Counter {
        var calls = 0
        var raised = 0
    }

    private struct Screen {
        let runtime: LoomRuntime
        let counter: Counter

        var texts: [String] {
            var texts: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            return texts
        }

        func tap(_ text: String) {
            runtime.root.forEachDescendant { if $0.style.text == text, let action = $0.style.onTap { runtime.perform(action: action, on: $0) } }
        }

        func calls(_ change: () -> Void) -> Int {
            counter.calls = 0
            change()
            _ = runtime.flush()
            return counter.calls
        }
    }

    private func screen(_ source: String, trust: LoomTrust = .app, compiledTiers: Bool = true, profiler: LoomProfiler? = nil) throws -> Screen {
        let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "Counts calls", functions: [
            LoomFunction("count", ["x"], kind: .pure, access: .public, summary: "Count"),
            LoomFunction("raise", kind: .action, access: .public, summary: "Raise all counts"),
            LoomFunction("echo", ["x"], kind: .source, access: .public, summary: "The argument")
        ])])
        let counter = Counter()
        libraries.implement("probe.count") { args in
            counter.calls += 1
            guard counter.raised > 0, let count = args.first?.asInt else { return args.first ?? .null }
            return .int(count + counter.raised)
        }
        libraries.implementAction("probe.raise") { _, _ in counter.raised += 1 }
        libraries.implementSource("probe.echo") { args, _, publish in
            publish(args.first ?? .null)
            return {}
        }
        let document = try LoomCompiler.compile("import probe\n" + work + "\n" + source, libraries: libraries)
        XCTAssertTrue(document.exprs.contains { $0.costlyHeight != nil })
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: trust, profiler: profiler)
        runtime.compiledTiers = compiledTiers
        runtime.activateSources()
        _ = runtime.flush()
        return Screen(runtime: runtime, counter: counter)
    }

    private let work = "func work(x) = [1, 2, 3].map(a => [a, x].map(b => [b, a].reduce(0, (c, d) => c + d)).reduce(0, (c, d) => c + d)).reduce(0, (c, d) => c + d)"

    private let cards = """
    state words = ["a", "b"]
    state count = 1
    state flag = false
    func card(n) {
        let list = words.map(w => [w, str(n)].filter(t => t != "").join("")).join(" ")
        return ["title": probe.count(list), "big": work(n) > 33, "size": words.count]
    }
    component Card(g) {
        VStack {
            Text(g.title).opacity(g.big ? 1 : 0.5)
            Text("size " + str(g.size))
            Text(g.title + "!").foreground(g.big ? "red" : "blue")
        }
    }
    VStack {
        Card(g: card(count))
        Card(g: card(count + 1))
        Text(str(flag))
    }
    """

    func testACostlyCallRunsOnceInOneUpdate() throws {
        for trust in [LoomTrust.app, .untrusted] {
            for compiledTiers in [true, false] {
                let screen = try screen(cards, trust: trust, compiledTiers: compiledTiers)
                XCTAssertEqual(screen.texts, ["a1 b1", "size 2", "a1 b1!", "a2 b2", "size 2", "a2 b2!", "false"])
                for n in 2...40 {
                    let calls = screen.calls { screen.runtime.set("count", .int(n)) }
                    XCTAssertEqual(calls, 2, "\(trust) \(compiledTiers) \(n)")
                    XCTAssertEqual(screen.texts, ["a\(n) b\(n)", "size 2", "a\(n) b\(n)!", "a\(n + 1) b\(n + 1)", "size 2", "a\(n + 1) b\(n + 1)!", "false"])
                }
                XCTAssertEqual(screen.calls { screen.runtime.set("words", .list([.string("c")])) }, 2)
                XCTAssertEqual(screen.texts, ["c40", "size 1", "c40!", "c41", "size 1", "c41!", "false"])
                XCTAssertEqual(screen.calls { screen.runtime.set("flag", .bool(true)) }, 0)
            }
        }
    }

    func testACostlyCallBehindAnotherFunctionRunsOnce() throws {
        for compiledTiers in [true, false] {
            let screen = try screen("""
            state count = 1
            func label(n) = str(probe.count(work(n)))
            func loud(n) = label(n) + "!"
            VStack { Text(loud(count)) Text(label(count)) Text(label(count) + "?") }
            """, compiledTiers: compiledTiers)
            for n in 2...40 {
                XCTAssertEqual(screen.calls { screen.runtime.set("count", .int(n)) }, 1, "\(compiledTiers) \(n)")
                let text = "\(3 * n + 18)"
                XCTAssertEqual(screen.texts, [text + "!", text, text + "?"])
            }
        }
    }

    func testAnAnswerThatAnActionChangesInTheSameUpdateIsSeen() throws {
        for compiledTiers in [true, false] {
            let screen = try screen("""
            state count = 1
            state round = 0
            func label(n) = str(probe.count(work(n)))
            VStack {
                Text(label(count)).onChange(of: count) {
                    probe.raise()
                    round = count
                }
                Text(label(count) + "/" + str(round))
            }
            """, compiledTiers: compiledTiers)
            for n in 2...40 {
                _ = screen.calls { screen.runtime.set("count", .int(n)) }
                XCTAssertEqual(screen.texts.last, "\(4 * n + 17)/\(n)", "\(compiledTiers)")
            }
        }
    }

    func testAStateThatASourceFillsInTheSameUpdateIsSeen() throws {
        for compiledTiers in [true, false] {
            let screen = try screen("""
            state count = 1
            state seen = "" from probe.echo(label(count))
            state extra = 0 from probe.echo(count)
            func label(n) = str(probe.count(work(n) + extra))
            VStack { Text(label(count)) Text(label(count) + "!") Text(seen) }
            """, compiledTiers: compiledTiers)
            for n in 2...40 {
                _ = screen.calls { screen.runtime.set("count", .int(n)) }
                let text = "\(4 * n + 18)"
                XCTAssertEqual(screen.texts, [text, text + "!", text], "\(compiledTiers)")
            }
        }
    }

    func testAnActionMakesEveryCall() throws {
        for compiledTiers in [true, false] {
            let screen = try screen("""
            state total = 0
            func roll(n) = probe.count(work(n))
            VStack {
                Text("one").onTap { total = roll(2) * 1000 + roll(2) }
                Text("two").onTap { total = roll(1) * 1000 + roll(1) }.opacity(roll(1) * 1000 + roll(1))
                Text(str(roll(1))) Text(str(total))
            }
            """, compiledTiers: compiledTiers)
            for tap in 1...40 {
                XCTAssertEqual(screen.calls { screen.tap("one") }, 2, "\(compiledTiers) \(tap)")
                XCTAssertEqual(screen.texts.last, "24024")
                XCTAssertEqual(screen.calls { screen.tap("two") }, 2, "\(compiledTiers) \(tap)")
                XCTAssertEqual(screen.texts.last, "21021")
            }
        }
    }

    func testAnActionKeepsItsCompiledForm() throws {
        let document = try LoomCompiler.compile("""
        state n = 1
        \(work)
        VStack { Text(str(work(n))) Text(str(work(n)) + "!") Text("go").onTap { n = work(n) % 7 } }
        """)
        let callers = document.exprs.indices.filter { document.exprs[$0].code.contains { if case .apply = $0 { true } else { false } } }
        XCTAssertEqual(callers.map { document.exprs[$0].reachesCostly }.sorted { $0 && !$1 }, [true, true, false])
        for i in callers {
            let kernel = try XCTUnwrap(Kernel.build(i, document.exprs))
            XCTAssertEqual(kernel.code.contains { $0.op == .applyV }, document.exprs[i].reachesCostly)
        }
    }

    func testOnlyIdenticalArgumentsAreTheSameCall() throws {
        let pairs: [(Value, Value, Int)] = [
            (.int(1), .int(1), 1), (.int(1), .double(1), 2), (.double(0), .double(-0.0), 2), (.string("\u{e9}"), .string("\u{e9}"), 1), (.string("\u{e9}"), .string("e\u{301}"), 2)
        ]
        for compiledTiers in [true, false] {
            let screen = try screen("""
            state a = nil
            state b = nil
            func show(row) = work(row.n) > 0 ? str(probe.count(row.x)) : ""
            VStack {
                Text(show(["n": 1, "x": a, "z": 2])) Text(show(["n": 1, "x": a, "z": 2]) + "!")
                Text(show(["n": 1, "x": b, "z": 2])) Text(show(["n": 1, "x": b, "z": 2]) + "!")
            }
            """, compiledTiers: compiledTiers)
            for round in 1...10 {
                for (i, (a, b, calls)) in pairs.enumerated() {
                    for (a, b, calls) in [(a, b, calls), (.null, .null, 1)] {
                        let made = screen.calls {
                            screen.runtime.set("a", a)
                            screen.runtime.set("b", b)
                        }
                        XCTAssertEqual(made, calls, "\(compiledTiers) \(round) \(i)")
                    }
                }
            }
        }
    }

    func testTheResultsAreThoseOfTheInterpreter() throws {
        let source = """
        state n = 0
        state rows = [["id": 1, "title": "a", "marks": [1, 2, 3]], ["id": 2, "title": "b", "marks": []]]
        state open = false
        func down(k) = k <= 0 ? "." : str(k) + down(k - 1)
        func total(row) = row.marks.map(m => m * n + 1).reduce(0, (a, b) => a + b)
        func card(row, big) {
            let sum = total(row) + work(n) % 7
            let name = big ? row.title + down(sum) : row.title
            return ["title": name, "sum": sum, "all": row.marks.map(m => str(m) + name), "part": [row, sum]]
        }
        component Lines(text) {
            VStack { Text(text) Text(text + "1") Text(text + "2") Text(text + "3") Text(text + "4") Text(text + "5") Text(text + "6") Text(text + "7") }
        }
        component Card(g, side) {
            VStack {
                Text(g.title)
                Text(str(g.sum) + g.all.join("/")).opacity(side.part[1] > 3 ? 1 : 0)
                if g.sum > 6 { for mark in g.all { Text(mark + str(g.sum)) } }
                Text(str(side.part[0].id) + side.title)
            }
        }
        VStack {
            for row in rows key row.id { Card(g: card(row, open), side: card(["id": n, "title": "x", "marks": [n]], row.id > 1)) }
            Lines(text: down(n)) Text(down(n * 2) + down(n * 2))
        }
        """
        var state: UInt64 = 7
        func random(_ limit: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(truncatingIfNeeded: state >> 33) % limit
        }
        for trust in [LoomTrust.app, .untrusted] {
            let plain = try screen(source, trust: trust, profiler: LoomProfiler())
            let screens = try [true, false].map { try screen(source, trust: trust, compiledTiers: $0) }
            for _ in 0..<150 {
                let change: (LoomRuntime) -> Void
                switch random(3) {
                case 0:
                    let n = random(40)
                    change = { $0.set("n", .int(n)) }
                case 1:
                    let open = random(2) == 0
                    change = { $0.set("open", .bool(open)) }
                default:
                    let rows: [Value] = (0..<random(4)).map { i in
                        ["id": .int(i), "title": .string("t\(random(3))"), "marks": .list((0..<random(5)).map { _ in .int(random(9)) })]
                    }
                    change = { $0.set("rows", .list(rows)) }
                }
                for screen in [plain] + screens {
                    change(screen.runtime)
                    _ = screen.runtime.flush()
                }
                for screen in screens {
                    XCTAssertEqual(screen.texts, plain.texts)
                    XCTAssertEqual(screen.runtime.exceeded, plain.runtime.exceeded)
                }
            }
        }
    }

    func testShortCallsAreNotKept() throws {
        for compiledTiers in [true, false] {
            let screen = try screen("""
            state marks = [1]
            func total(marks) = probe.count(marks.count) + marks.map(m => work(m)).reduce(0, (a, b) => a + b)
            VStack { \((1...8).map { "Text(\"\($0) \" + str(total(marks)))" }.joined(separator: " ")) }
            """, compiledTiers: compiledTiers)
            for n in 2...40 {
                XCTAssertEqual(screen.calls { screen.runtime.set("marks", .list([])) }, 8, "\(compiledTiers) \(n)")
                XCTAssertEqual(screen.calls { screen.runtime.set("marks", .list([.int(n)])) }, 1, "\(compiledTiers) \(n)")
            }
        }
    }

    func testAFunctionWhoseCallsDoNotRepeatPauses() throws {
        for compiledTiers in [true, false] {
            let screen = try screen("""
            state n = 1
            state isSame = false
            func label(x) = str(probe.count(work(x)))
            VStack { \((1...20).map { "Text(label(isSame ? n : n + \($0)))" }.joined(separator: " ")) Text(label(n)) Text(label(n) + "!") }
            """, compiledTiers: compiledTiers)
            for n in 2...60 { XCTAssertGreaterThan(screen.calls { screen.runtime.set("n", .int(n)) }, 20, "\(compiledTiers) \(n)") }
            for n in 61...120 {
                _ = screen.calls {
                    screen.runtime.set("isSame", .bool(true))
                    screen.runtime.set("n", .int(n))
                }
            }
            XCTAssertEqual(screen.calls { screen.runtime.set("n", .int(121)) }, 1, "\(compiledTiers)")
        }
    }

    func testValuesAreFreeAfterTheUpdate() throws {
        let screen = try screen("""
        state text = nil
        func marks(t) = work(1) > 0 ? [1, 2, 3].map(n => [str(n), str(t == nil)].join("")).join(",") : ""
        VStack { Text(marks(text)) Text(marks(text) + "!") }
        """)
        weak var held: LoomParsedSpans?
        for _ in 0..<3 {
            autoreleasepool {
                let spans = LoomParsedSpans(plain: "a")
                held = spans
                screen.runtime.set("text", .spans(spans))
                _ = screen.runtime.flush()
            }
            XCTAssertEqual(screen.texts, ["1false,2false,3false", "1false,2false,3false!"])
            XCTAssertNotNil(held)
            screen.runtime.set("text", .null)
            _ = screen.runtime.flush()
            XCTAssertNil(held)
        }
    }

    func testAFunctionIsCostlyWhenTheSameCallStandsAtSeveralPlaces() throws {
        func costly(_ calls: [String], inActions actions: [String] = []) throws -> Int {
            let document = try LoomCompiler.compile("""
            state n = 0
            state open = false
            state row = ["id": 1]
            \(work)
            func maybe(x) = x > 100 ? work(x * 2) : 0
            func small(x) = x > 100 ? x * 2 : 0
            func down(x) = x <= 0 ? 0 : 1 + down(x - 1)
            VStack {
                \(calls.enumerated().map { "Text(\"\($0.offset)\" + str(\($0.element)))" }.joined(separator: " "))
                \(actions.map { "Text(\"a\").onTap { n = \($0) }" }.joined(separator: " "))
            }
            """)
            return document.exprs.filter { $0.costlyHeight != nil }.count
        }
        for call in ["work(n)", "work(n + 1)", "work(row.id)", "work(open ? n : 1)", "work(open ? n : row.id > 1 ? 2 : 3)", "work(open || n > 1 ? 1 : 2)", "work(row.id ?? n)", "work(max(n, 2))"] {
            XCTAssertEqual(try costly([call]), 0, call)
            XCTAssertEqual(try costly([call, call]), 1, call)
            XCTAssertEqual(try costly([call, "[n, \(call), 1]"]), 1, call)
            XCTAssertEqual(try costly([call], inActions: [call, call]), 0, call)
        }
        for (first, second) in [
            ("work(n)", "work(n + 1)"), ("work(n + 1)", "work(n + 2)"), ("work(open ? n : 1)", "work(open ? n : 2)"), ("work(open ? 2 : 1)", "work(n > 2 ? 2 : 1)"),
            ("work(open || n > 1 ? 1 : 2)", "work(open && n > 1 ? 1 : 2)"), ("work(row.id)", "work(row)")
        ] {
            XCTAssertEqual(try costly([first, second]), 0, "\(first) \(second)")
        }
        for call in ["maybe(n)", "down(n)"] {
            XCTAssertEqual(try costly([String](repeating: call, count: 7) + ["maybe(n + 1)", "down(n + 1)"]), 0, call)
            XCTAssertEqual(try costly([String](repeating: call, count: 8)), 1, call)
        }
        XCTAssertEqual(try costly([String](repeating: "small(n)", count: 8)), 0)
    }

    func testTheCostOfACall() {
        func work(_ steps: Int) -> [Instr] { [Instr](repeating: .unary(.not), count: steps) }
        func heights(_ functions: [[Instr]], places: Int) -> [Int?] {
            var exprs = functions.map { Expr(code: $0) }
            for i in functions.indices { for n in 0..<places { exprs.append(Expr(code: [.push(.int(i)), .apply(Int32(i), 1)] + work(n))) } }
            Expr.link(&exprs, shownBy: exprs.indices.dropFirst(functions.count).map { Node(kind: .text, props: [Prop(.text, .expr(Int32($0)))]) })
            for (i, expr) in exprs.enumerated() where i >= functions.count {
                XCTAssertNil(expr.costlyHeight)
                XCTAssertEqual(expr.reachesCostly, exprs[(i - functions.count) / places].reachesCostly)
            }
            return exprs.prefix(functions.count).map(\.costlyHeight)
        }
        let plain = { (steps: Int) in [.local(0)] + work(steps - 1) }
        let branches = { (first: Int, second: Int) in
            let start = Int32(first + 3), end = start + Int32(second)
            return [.local(0), .jumpIfFalse(start)] + work(first) + [.jump(end)] + work(second)
        }
        XCTAssertEqual(heights([plain(255), plain(256), branches(100, 153), branches(253, 0), branches(1, 252)], places: 8), [nil, 0, 0, 0, 0])
        XCTAssertEqual(heights([plain(256), plain(4096)], places: 7), [nil, 0])
        XCTAssertEqual(heights([plain(2047), plain(2048), branches(1, 4096), branches(4096, 1), branches(1, 4) + work(2046)], places: 2), [nil, 0, nil, nil, 0])
        XCTAssertEqual(heights([plain(4096)], places: 1), [nil])
        XCTAssertEqual(heights([[.slot(0), .each(.map, 1, 1)], [.local(1)] + work(20), [.local(0), .apply(0, 1)]], places: 8), [1, nil, 2])
        XCTAssertEqual(heights([[.slot(0), .each(.map, 1, 1)], [.local(1)] + work(130), [.local(0), .apply(0, 1)]], places: 2), [1, nil, 2])
        XCTAssertEqual(heights([[.local(0), .jumpIfFalse(4), .local(0), .jump(6), .local(0), .apply(0, 1)]], places: 8), [33])
    }

    func testTheSearchForCostlyFunctionsEnds() {
        func isFound(after chains: Int) -> Bool {
            var exprs = [Expr(code: [.local(0)] + [Instr](repeating: .unary(.not), count: 300))]
            for i in 0..<chains { exprs.append(Expr(code: [.push(.int(i))] + [Instr](repeating: .apply(0, 1), count: 48))) }
            for i in 0..<8 { exprs.append(Expr(code: [.push(.int(-1)), .apply(0, 1)] + [Instr](repeating: .unary(.not), count: i))) }
            Expr.link(&exprs, shownBy: exprs.indices.dropFirst().map { Node(kind: .text, props: [Prop(.text, .expr(Int32($0)))]) })
            return exprs[0].costlyHeight != nil
        }
        XCTAssertTrue(isFound(after: 0))
        XCTAssertTrue(isFound(after: 50))
        XCTAssertFalse(isFound(after: 60))
    }

    func testTheDepthLimitStaysWhereItWas() throws {
        let functions = (0..<40).map { "func f\($0)(x) = f\($0 + 1)(x) + 1" }
        let source = (["state n = 0", "func f40(x) = work(x)"] + functions + [
            "VStack { Text(str(f0(n))) Text(str(f0(n)) + \"!\") Text(str(f8(n))) Text(str(f9(n))) Text(str(f10(n))) Text(str(f39(n))) }",
        ]).joined(separator: "\n")
        let plain = try screen(source, profiler: LoomProfiler())
        let screens = try [true, false].map { try screen(source, compiledTiers: $0) }
        for n in 1...40 {
            for screen in [plain] + screens { _ = screen.calls { screen.runtime.set("n", .int(n)) } }
            XCTAssertEqual(plain.texts.last, "\(3 * n + 19)")
            for screen in screens { XCTAssertEqual(screen.texts, plain.texts, "\(n)") }
        }
    }

    func testTheStepLimitStaysWhereItWas() throws {
        let source = """
        state n = 0
        func rows(x) = range(0, x).map(a => range(0, 100).map(b => a * b + x).count).count + work(x)
        VStack { Text(str(rows(n)) + str(rows(n))) Text(str(rows(n))) Text(str(rows(n + 1))) Text(str(n)) }
        """
        for trust in [LoomTrust.app, .untrusted] {
            let plain = try screen(source, trust: trust, profiler: LoomProfiler())
            let screens = try [true, false].map { try screen(source, trust: trust, compiledTiers: $0) }
            for n in [1, 2_000, 700, 1_400, 3, 1_000, 5] {
                for screen in [plain] + screens { _ = screen.calls { screen.runtime.set("n", .int(n)) } }
                for screen in screens {
                    XCTAssertEqual(screen.texts, plain.texts, "\(trust) \(n)")
                    XCTAssertEqual(screen.runtime.exceeded, plain.runtime.exceeded, "\(trust) \(n)")
                }
            }
        }
    }

    func testTheLongerBranchInAKernelDoesNotEndAnExpression() throws {
        let term = (3...6).map { "(r * \($0) + k) * (r + \($0) + k)" }.joined(separator: " - ")
        let source = """
        state n = 0
        func total(k) = range(0, 1500).map(r => r < 0 ? \(term) : k).reduce(0, (a, b) => a + b) + work(k)
        VStack { Text(str(total(n)) + " / " + str(total(n))) }
        """
        for compiledTiers in [true, false] {
            let screen = try screen(source, trust: .untrusted, compiledTiers: compiledTiers)
            for n in 1...24 {
                _ = screen.calls { screen.runtime.set("n", .int(n)) }
                XCTAssertEqual(screen.texts, ["\(1503 * n + 18) / \(1503 * n + 18)"], "\(compiledTiers)")
                XCTAssertNil(screen.runtime.exceeded)
            }
        }
    }
}
