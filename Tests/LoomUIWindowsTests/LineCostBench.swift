import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class LineCostBench: XCTestCase {
    static let cases: [(String, String)] = [
        ("short", "Hello, world"),
        ("message", "Are we still meeting at the station tomorrow morning? I can bring the documents and the keys if you need them."),
        ("bidi", "Meeting at שלום עולם tomorrow, then lunch at the place on the corner"),
        ("emoji", "Great \u{1F44D}\u{1F600} see you there \u{1F389}"),
    ]
    static let paragraph = String(repeating: "Are we still meeting at the station tomorrow morning? I can bring the documents. ", count: 8)

    private func time(_ n: Int, _ body: () -> Void) -> Double {
        var samples: [Double] = []
        for _ in 0..<7 {
            let t = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<n { body() }
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - t) / Double(n) / 1000)
        }
        return samples.sorted()[3]
    }

    func testLineCost() throws {
        guard ProcessInfo.processInfo.environment["LOOM_BENCH"] != nil else { throw XCTSkip("LOOM_BENCH") }
        let style = LoomTextStyle(font: .systemFont(ofSize: 14), ink: .context)
        var sink: CGFloat = 0
        for (name, text) in Self.cases {
            let runs = [LoomTextRun(text: text, style: style)]
            for _ in 0..<50 { sink += LoomTextLine(runs: runs).width }
            let us = time(500) { sink += LoomTextLine(runs: runs).width }
            print("BENCH line \(name) \(text.utf16.count) units: \(String(format: "%.1f", us)) us")
        }
        let runs = [LoomTextRun(text: Self.paragraph, style: style)]
        let us = time(50) {
            let shaper = LoomTextShaper(runs: runs)
            var start = 0
            while start < Self.paragraph.utf16.count {
                let count = shaper.breakCount(from: start, width: 300)
                sink += shaper.line(from: start, count: count).width
                start += max(1, count)
            }
        }
        print("BENCH wrap \(Self.paragraph.utf16.count) units at 300: \(String(format: "%.1f", us)) us")
        var lines = 0
        var at = 0
        let counter = LoomTextShaper(runs: runs)
        while at < Self.paragraph.utf16.count {
            at += max(1, counter.breakCount(from: at, width: 300))
            lines += 1
        }
        print("BENCH wrap makes \(lines) lines")
        let cold = time(50) {
            let shaper = LoomTextShaper(runs: runs)
            var start = 0
            while start < Self.paragraph.utf16.count {
                start += max(1, shaper.breakCount(from: start, width: 300))
            }
        }
        print("BENCH shaper and breaks, no lines: \(String(format: "%.1f", cold)) us")
        let made = time(500) { sink += CGFloat(LoomTextShaper(runs: runs).breakCount(from: 600, width: 1000)) }
        print("BENCH shaper alone: \(String(format: "%.1f", made)) us")
        let shaper = LoomTextShaper(runs: runs)
        let breaks = time(50) {
            var start = 0
            while start < Self.paragraph.utf16.count {
                start += max(1, shaper.breakCount(from: start, width: 300))
            }
        }
        print("BENCH breaks only (warm shaper): \(String(format: "%.1f", breaks)) us")
        print("BENCH sink \(sink)")
    }
}
