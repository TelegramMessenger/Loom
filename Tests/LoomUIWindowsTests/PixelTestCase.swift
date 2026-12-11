import Foundation
import XCTest
import LoomGeometry
import LoomWindows
@testable import LoomUICore
@testable import LoomUIWindows
import UWP

class PixelTestCase: XCTestCase {
    static let thread = try! LoomCompositionThread()
    let red = LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    let green = LoomCoreColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    let blue = LoomCoreColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    private var queue: [() -> Void] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?

    override func setUp() {
        super.setUp()
        _ = Self.thread
        savedSchedule = LoomTransaction.schedule
        LoomTransaction.schedule = { [unowned self] work in queue.append(work) }
    }

    override func tearDown() {
        drain()
        Self.thread.clock.letGo()
        LoomTransaction.schedule = savedSchedule!
        super.tearDown()
    }

    private func drain() {
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
    }

    struct Image {
        let pixels: [UInt32]

        func red(_ x: Int, _ y: Int) -> Int {
            Int((pixels[y * 200 + x] >> 16) & 255)
        }

        func green(_ x: Int, _ y: Int) -> Int {
            Int((pixels[y * 200 + x] >> 8) & 255)
        }

        func blue(_ x: Int, _ y: Int) -> Int {
            Int(pixels[y * 200 + x] & 255)
        }

        func name(_ x: Int, _ y: Int) -> Character {
            let p = pixels[y * 200 + x]
            let r = (p >> 16) & 255, g = (p >> 8) & 255, b = p & 255
            if r > 200 && g < 60 && b < 60 { return "R" }
            if g > 200 && r < 60 && b < 60 { return "G" }
            if b > 200 && r < 60 && g < 60 { return "B" }
            return "."
        }

        func row(_ y: Int, _ color: Character) -> ClosedRange<Int>? {
            span((0..<200).map { name($0, y) }, color)
        }

        func column(_ x: Int, _ color: Character) -> ClosedRange<Int>? {
            span((0..<200).map { name(x, $0) }, color)
        }

        private func span(_ line: [Character], _ color: Character) -> ClosedRange<Int>? {
            guard let first = line.firstIndex(of: color), let last = line.lastIndex(of: color) else { return nil }
            return first...last
        }
    }

    func layer(_ frame: CGRect, _ color: LoomCoreColor? = nil) -> LoomCoreLayer {
        let layer = LoomCoreLayer()
        layer.frame = frame
        layer.backgroundColor = color
        return layer
    }

    func render(at media: Double? = nil, shownFirst: Bool = false, _ build: (LoomCoreLayer) -> Void, then change: ((LoomCoreLayer) -> Void)? = nil) throws -> Image {
        let root = layer(CGRect(x: 0, y: 0, width: 200, height: 200), LoomCoreColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        build(root)
        let host = LoomVisualHost(root: root, thread: Self.thread)
        LoomTransaction.flush()
        drain()
        if shownFirst, let media {
            Self.thread.clock.hold(atMedia: media)
            for _ in 0..<3 { _ = try VisualCapture.capture(host.visual, 2000) }
        }
        if let change {
            change(root)
            LoomTransaction.flush()
            drain()
        }
        if let media { Self.thread.clock.hold(atMedia: media) }
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(host.visual, 2000) }
        XCTAssertEqual(pixels.count, 200 * 200)
        return Image(pixels: pixels.count == 200 * 200 ? pixels : Array(repeating: 0, count: 200 * 200))
    }

    func assertSame(_ animated: Image, _ still: Image, file: StaticString = #filePath, line: UInt = #line) {
        for at in stride(from: 2, to: 200, by: 4) {
            for color: Character in ["R", "G", "B"] {
                for (shown, expected, name) in [(animated.row(at, color), still.row(at, color), "row"), (animated.column(at, color), still.column(at, color), "column")] {
                    guard let expected else {
                        XCTAssertNil(shown, "\(name) \(at) \(color)", file: file, line: line)
                        continue
                    }
                    assertSpan(shown, expected, within: 1, file: file, line: line)
                }
            }
        }
    }

    func assertSpan(_ span: ClosedRange<Int>?, _ expected: ClosedRange<Int>, within slack: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
        guard let span else { return XCTFail("no pixels where \(expected) was expected", file: file, line: line) }
        XCTAssertLessThanOrEqual(abs(span.lowerBound - expected.lowerBound), slack, "\(span) against \(expected)", file: file, line: line)
        XCTAssertLessThanOrEqual(abs(span.upperBound - expected.upperBound), slack, "\(span) against \(expected)", file: file, line: line)
    }
}
