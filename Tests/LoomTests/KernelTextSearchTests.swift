import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class KernelTextSearchTests: XCTestCase {
    func testIteratingExpressionsCompileImmediatelyInAppTrustOnly() throws {
        LoomDocumentCache.purge()
        let doc = try LoomCompiler.compile("""
        state items = ["Alpha", "Beta", "Gamma"]
        state query = "a"
        VStack {
            let found = filter(items, it => query == "" || contains(lower(it), query))
            Text("\\(count(found))")
        }
        """)
        let untrusted = LoomRuntime(document: doc, trust: .untrusted)
        _ = untrusted.flush()
        XCTAssertEqual(untrusted.compiledKernelCount, 0)

        let user = LoomRuntime(document: doc, trust: .user)
        _ = user.flush()
        XCTAssertEqual(user.compiledKernelCount, 0)

        let app = LoomRuntime(document: doc, trust: .app)
        _ = app.flush()
        XCTAssertGreaterThan(app.compiledKernelCount, 0)
    }

    func testLoopIndexedTextMemoStaysAlignedAcrossShortCircuitBranches() throws {
        let doc = try LoomCompiler.compile("""
        state chats = []
        state query = ""
        func matches(text, q) = q == "" || contains(lower(text), q)
        VStack {
            let q = lower(trim(query))
            let found = filter(chats, c => matches(c.title, q) || matches(c.text, q))
            Text("\\(count(found)):\\(join(map(found, c => str(c.id)), \",\"))")
        }
        """)
        let filterIndex = try XCTUnwrap(doc.exprs.indices.first { doc.exprs[$0].iterates })
        let kernel = try XCTUnwrap(Kernel.build(filterIndex, doc.exprs, speculate: true))
        XCTAssertEqual(kernel.memoCount, 2)
        XCTAssertEqual(kernel.memoIndices.count, 2)
        XCTAssertTrue(kernel.memoIndices.allSatisfy { $0 >= 0 })

        let titles = ["Station Crew", "Marta", "Пётр Иванов", "Ѐжик Ёлка Якорь", "Chloé", "Bridge Notes", "Zoë Team"]
        let bodies = ["bring coffee tomorrow", "near the Station at 9", "Привет завтра", "meeting moved to Thursday", "عندما 日本語 🎉", "A\u{0301}B e\u{0301} I\u{0307}"]
        var chats: [Value] = (0 ..< 140).map { i in
            .record([
                "id": .int(i),
                "title": .string("\(titles[i % titles.count]) \(i)"),
                "text": .string("\(bodies[(i * 7) % bodies.count]) #\(i)")
            ])
        }

        let runtime = LoomRuntime(document: doc, initialState: ["chats": .list(chats)], trust: .app)
        _ = runtime.flush()
        let chatsSlot = try XCTUnwrap(doc.slot(named: "chats"))
        let qLocal = ["", "s", "st", "station", "", "п", "при", "привет", "ёлка", "chloé", "thursday", "🎉", ""]

        for (step, rawQuery) in qLocal.enumerated() {
            if step % 3 == 1 {
                let target = (step * 19) % chats.count
                chats[target] = .record([
                    "id": .int(target),
                    "title": .string("Updated \(step)"),
                    "text": .string("Station Привет Ёлка Thursday \(step)")
                ])
                runtime.set("chats", .list(chats))
            }
            runtime.set("query", .string(rawQuery))
            _ = runtime.flush()

            var slots = [Value](repeating: .null, count: doc.state.count)
            slots[chatsSlot] = .list(chats)
            let q = Value.string(rawQuery.lowercased())
            let expected = VM.eval(doc.exprs[filterIndex], slots: slots, locals: [q], env: nil, program: doc.exprs)
            var work = 0
            let got = try XCTUnwrap(kernel.run(slots, ValueBuffer([q]), nil, doc.exprs, &work))
            XCTAssertEqual(got, expected, "step \(step) query \(rawQuery)")
        }
        XCTAssertEqual(kernel.deopts, 0)
    }

    func testDominatingPureCallsShareResultsAndKeepImpureCallsSeparate() throws {
        let doc = try LoomCompiler.compile("""
        state out = []
        func at(text, q) = q == "" ? -1 : indexOf(lower(text), q)
        func marked(text, q) = at(text, q) < 0 ? [["text": text]] : [
            ["text": substring(text, 0, at(text, q))],
            ["text": substring(text, at(text, q), at(text, q) + count(q)), "color": "accent"],
            ["text": substring(text, at(text, q) + count(q))]
        ]
        on run(text, q) { out = marked(text, q) }
        VStack { Text("ok") }
        """)
        let markedIndex = try XCTUnwrap(doc.exprs.indices.max { doc.exprs[$0].code.count < doc.exprs[$1].code.count })
        let kernel = try XCTUnwrap(Kernel.build(markedIndex, doc.exprs, speculate: true))
        let lowerCalls = kernel.code.filter { $0.op == .callV && $0.c == Int32(Builtin.lower.rawValue) }.count
        let indexCalls = kernel.code.filter { $0.op == .callV && $0.c == Int32(Builtin.indexOf.rawValue) }.count
        let countCalls = kernel.code.filter { $0.op == .callV && $0.c == Int32(Builtin.count.rawValue) }.count
        XCTAssertEqual(lowerCalls, 1)
        XCTAssertEqual(indexCalls, 1)
        XCTAssertEqual(countCalls, 1)

        let cases: [(String, String)] = [
            ("Near the Station tomorrow", "station"),
            ("Near the Station tomorrow", ""),
            ("Near the Station tomorrow", "missing"),
            ("👩🏽‍💻 Привет станция!", "привет"),
            ("a\r\nb Station", "station"),
            ("Chloé & Zoë", "zoë")
        ]
        for (text, q) in cases {
            let locals: [Value] = [.string(text), .string(q)]
            let expected = VM.eval(doc.exprs[markedIndex], slots: [], locals: locals, env: nil, program: doc.exprs)
            var steps = 0
            let got = try XCTUnwrap(kernel.run([], ValueBuffer(locals), nil, doc.exprs, &steps))
            XCTAssertEqual(got, expected, "\(text) / \(q)")
        }

        final class SeedRecorder: LoomEnvironment, LoomSeedObserver {
            var seeds: [Int] = []
            func localized(_ key: String) -> String { key }
            func seed(_ value: Int) { seeds.append(value) }
        }
        let randomDoc = try LoomCompiler.compile("""
        state out = 0
        func roll(n) = random(n, 100)
        on go(n) { out = roll(n) + roll(n) }
        Text("r")
        """)
        let rollIndex = try XCTUnwrap(randomDoc.exprs.indices.max { randomDoc.exprs[$0].code.count < randomDoc.exprs[$1].code.count })
        let rollKernel = try XCTUnwrap(Kernel.build(rollIndex, randomDoc.exprs, speculate: true))
        let recorder = SeedRecorder()
        var steps = 0
        _ = rollKernel.run([], ValueBuffer([.int(7)]), recorder, randomDoc.exprs, &steps)
        XCTAssertEqual(recorder.seeds, [7, 7])

        let randFn = Expr(code: [.frame(1), .local(0), .push(.int(100)), .call(.random, 2)])
        let randPair = Expr(code: [.push(.int(7)), .apply(0, 1), .push(.int(7)), .apply(0, 1), .makeList(2)])
        let randProgram = [randFn, randPair]
        let randKernel = try XCTUnwrap(Kernel.build(1, randProgram, speculate: true))
        let randRecorder = SeedRecorder()
        var randSteps = 0
        _ = randKernel.run([], .empty, randRecorder, randProgram, &randSteps)
        XCTAssertEqual(randRecorder.seeds, [7, 7])

        final class CountingEnv: LoomEnvironment {
            var count = 0
            func localized(_ key: String) -> String {
                count += 1
                return "\(key)#\(count)"
            }
        }
        let envFn = Expr(code: [.frame(1), .local(0), .call(.l10n, 1)])
        let envPair = Expr(code: [.push(.string("k")), .apply(0, 1), .push(.string("k")), .apply(0, 1), .makeList(2)])
        let envProgram = [envFn, envPair]
        let envKernel = try XCTUnwrap(Kernel.build(1, envProgram, speculate: true))
        let env = CountingEnv()
        var envSteps = 0
        let pair = try XCTUnwrap(envKernel.run([], .empty, env, envProgram, &envSteps)?.asList)
        XCTAssertEqual(pair, [.string("k#1"), .string("k#2")])

        let signFn = Expr(code: [.frame(1), .local(0), .push(.double(-1.0)), .call(.atan2, 2)])
        let signPair = Expr(code: [.push(.double(0.0)), .apply(0, 1), .push(.double(-0.0)), .apply(0, 1), .makeList(2)])
        let signProgram = [signFn, signPair]
        let signKernel = try XCTUnwrap(Kernel.build(1, signProgram, speculate: true))
        var signSteps = 0
        let signGot = try XCTUnwrap(signKernel.run([], .empty, nil, signProgram, &signSteps)?.asList)
        XCTAssertEqual(signGot.count, 2)
        XCTAssertGreaterThan(signGot[0].asDouble ?? 0, 0)
        XCTAssertLessThan(signGot[1].asDouble ?? 0, 0)
    }

    func testReusedPureCallsKeepTheirInputCost() throws {
        func check(_ source: String, _ locals: [Value]) throws {
            let doc = try LoomCompiler.compile(source)
            let index = try XCTUnwrap(doc.exprs.indices.max { doc.exprs[$0].code.count < doc.exprs[$1].code.count })
            let kernel = try XCTUnwrap(Kernel.build(index, doc.exprs, speculate: true))
            var expectedSteps = 0
            let expected = VM.eval(doc.exprs[index], slots: [], locals: locals, env: nil, program: doc.exprs, work: &expectedSteps)
            var steps = 0
            let got = try XCTUnwrap(kernel.run([], ValueBuffer(locals), nil, doc.exprs, &steps))
            XCTAssertEqual(got, expected)
            XCTAssertEqual(steps, expectedSteps)
        }

        let text = String(repeating: "A", count: 1024)
        try check("""
        state out = ""
        func twice(text) = lower(text) + lower(text)
        on go(text) { out = twice(text) }
        Text("ok")
        """, [.string(text)])
        try check("""
        state out = 0
        func at(text, q) = indexOf(lower(text), q)
        func twice(text, q) = at(text, q) + at(text, q)
        on go(text, q) { out = twice(text, q) }
        Text("ok")
        """, [.string(text), .string("a")])
    }

    func testSubstringAndCharacterIndexPreserveGraphemeClusters() {
        let samples = [
            "",
            "a",
            "plain ascii string",
            "Chloé Dubois",
            "e\u{0301}clair e",
            "\r\nline\r\n",
            "1\u{FE0F}\u{20E3}key",
            "👩🏽‍💻code",
            "\u{0600}a a",
            "🇯🇵flag",
            "Привет станция Ёлка"
        ]
        for text in samples {
            let chars = Array(text)
            XCTAssertEqual(LoomText.substring(text, from: -2, to: 1), String(chars.prefix(1)), "\(text) negative from")
            for from in 0 ... chars.count + 1 {
                let expectedTail = from < chars.count ? String(chars[from...]) : ""
                XCTAssertEqual(LoomText.substring(text, from: from, to: nil), expectedTail, "\(text) from \(from)")
                for to in 0 ... chars.count + 1 {
                    let lo = min(from, chars.count)
                    let hi = min(max(lo, to), chars.count)
                    let expected = String(chars[lo ..< hi])
                    XCTAssertEqual(LoomText.substring(text, from: from, to: to), expected, "\(text) [\(from)..<\(to)]")
                }
            }
        }

        for a in UInt8(1) ... UInt8(127) {
            for b in UInt8(1) ... UInt8(127) {
                let pair = String(UnicodeScalar(a)) + String(UnicodeScalar(b))
                XCTAssertEqual(LoomText.substring(pair, from: 0, to: 1), String(pair.prefix(1)))
            }
        }

        let needles = ["", "a", "e", "e\u{0301}", "ascii", "line", "\r\n", "\n", "станция", "ст", "Ё", "code", "missing"]
        for text in samples {
            let chars = Array(text)
            for needle in needles {
                let needleChars = Array(needle)
                for start in -1 ... chars.count + 1 {
                    let expected: Int
                    if start < 0 || start > chars.count {
                        expected = -1
                    } else if needleChars.isEmpty {
                        expected = start
                    } else {
                        var found = -1
                        if needleChars.count <= chars.count - start {
                            for idx in start ... (chars.count - needleChars.count) {
                                if Array(chars[idx ..< idx + needleChars.count]) == needleChars {
                                    found = idx
                                    break
                                }
                            }
                        }
                        expected = found
                    }
                    XCTAssertEqual(VM.characterIndex(of: needle, in: text, from: start), expected, "\(text.debugDescription) / \(needle.debugDescription) @ \(start)")
                }
            }
        }
    }
}
