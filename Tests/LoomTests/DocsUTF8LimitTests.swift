import XCTest
@testable import LoomCompiler

final class DocsUTF8LimitTests: XCTestCase {

    func testExactAndPrefixMatchesFillTheBudgetBeforeTypos() {
        let sections = ["store", "storefront", "storehouse", "story", "stork"].map {
            LoomDocSection(id: $0, title: $0, kind: "topic", text: $0)
        }
        let expected = ["store", "storefront", "storehouse"]
        for input in [sections, Array(sections.reversed())] {
            let index = LoomDocIndex(input)
            XCTAssertEqual(index.rank("store").map(\.section.id), expected)
        }
    }

    func testExpansionLimitsBreakTiesConsistently() {
        let prefixes = (10...39).map { "widget\($0)q" }
        let words = prefixes + ["stone", "store", "stole", "stove", "stoke"]
        let sections = words.map { LoomDocSection(id: $0, title: $0, kind: "topic", text: $0) }
        for input in [sections, Array(sections.reversed())] {
            let index = LoomDocIndex(input)
            XCTAssertEqual(index.expansions("widget").map(\.0), Array(prefixes.prefix(24)))
            XCTAssertEqual(index.expansions("stoxe").map(\.0), ["stoke", "stole", "stone"])
        }
    }

    func testTopRankedDocsKeepScoresAndMatchesFromLongResults() {
        let sections = (0..<800).map { index in
            LoomDocSection(id: "reference/\(index)", title: "Preview motion timing",
                           kind: index.isMultiple(of: 3) ? "property" : "function", names: "motion.preview",
                           keywords: index.isMultiple(of: 17) ? "velocity" : "interpolation",
                           text: "Preview motion between points using timing and interpolation.",
                           prior: index.isMultiple(of: 7) ? 1.2 : 1)
        }
        let index = LoomDocIndex(sections)
        let kindsToTest: [Set<String>?] = [nil, ["property"]]
        for kinds in kindsToTest {
            let expected = Array(index.rank("preview motion velocity", kinds: kinds, limit: 900).prefix(10))
            let selected = index.rank("preview motion velocity", kinds: kinds, limit: 10)
            XCTAssertEqual(selected.count, 10)
            XCTAssertEqual(selected.map(\.section.id), expected.map(\.section.id))
            XCTAssertEqual(selected.map(\.score), expected.map(\.score))
            XCTAssertEqual(selected.map(\.parts), expected.map(\.parts))
            XCTAssertEqual(selected.map(\.matched), expected.map(\.matched))
            XCTAssertTrue(selected.allSatisfy { $0.matched.contains("preview") && $0.matched.contains("motion") })
        }
    }

    func testEmbeddedGrepResultsFitTheAdvertisedByteLimit() throws {
        let output = try XCTUnwrap(LoomDocs.lookup("grep to"))
        XCTAssertLessThanOrEqual(output.utf8.count, 4000)
        XCTAssertTrue(output.contains("cut at 4000 bytes"))
        XCTAssertGreaterThan(output.split(separator: "\n").count, 20)
    }

    func testShortBudgetsKeepWholeGraphemesAndUncutText() {
        let emoji = "👩🏽‍💻"
        let width = emoji.utf8.count
        XCTAssertEqual(LoomDocs.clip(emoji + "éé", width + 1), emoji)
        XCTAssertEqual(LoomDocs.clip(emoji + "éé", width - 1), "")
        XCTAssertEqual(LoomDocs.clip(emoji, width), emoji)
        XCTAssertEqual(LoomDocs.clip("ééééé", 9), "éééé")
        XCTAssertEqual(LoomDocs.clip("é", 0), "")
    }
}
