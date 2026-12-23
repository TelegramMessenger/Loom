@testable import LoomUI
import Foundation
import LoomCore
import XCTest

final class MetalGlassPathVerdictsTests: XCTestCase {
    private let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
    private let square: [MetalGlassPathSDF.Step] = [.move([0, 0]), .line([90, 0]), .line([90, 90]), .close]
    private var verdicts = MetalGlassPathVerdicts<Int>()
    private var asked: [Int] = []

    override func setUp() {
        verdicts = MetalGlassPathVerdicts()
        asked = []
    }

    private func fill(_ path: Int, box: CGRect? = nil, scale: Double = 2, elements: Int = 4, _ steps: [MetalGlassPathSDF.Step]? = nil) -> Bool {
        verdicts.fillable(path, box: box ?? rect, scale: scale, elements: { _ in elements }) { path, _ in
            asked.append(path)
            return steps ?? square
        }
    }

    private func build(_ path: Int, rect: CGRect? = nil, scale: Double = 2, elements: Int = 4, _ steps: [MetalGlassPathSDF.Step]? = nil) -> Bool {
        verdicts.buildable(path, rect: rect ?? self.rect, scale: scale, elements: { _ in elements }) { path, _ in
            asked.append(path)
            return steps ?? square
        }
    }

    private func star(_ points: Int, turns: Int) -> [MetalGlassPathSDF.Step] {
        [.move([95, 50])] + (1..<points).map { i in
            let a = Double(i * turns) / Double(points) * 2 * Double.pi
            return .line([50 + 45 * cos(a), 50 + 45 * sin(a)])
        } + [.close]
    }

    func testAnAnswerIsRememberedForTheSamePathRectScaleAndQuestion() {
        XCTAssertTrue(fill(1))
        XCTAssertTrue(fill(1, []))
        XCTAssertEqual(asked, [1])
        XCTAssertFalse(fill(2, []))
        XCTAssertFalse(fill(1, box: rect.offsetBy(dx: 1, dy: 0), []))
        XCTAssertFalse(fill(1, scale: 1, []))
        XCTAssertFalse(build(1, []))
        XCTAssertEqual(asked, [1, 2, 1, 1, 1])
        XCTAssertFalse(fill(2))
        XCTAssertFalse(build(1))
        XCTAssertEqual(asked.count, 5)
    }

    func testTheOldestAnswerLeavesAFullMemory() {
        for path in 0..<MetalGlassPathVerdicts<Int>.limit { XCTAssertTrue(fill(path)) }
        XCTAssertTrue(fill(0, []))
        XCTAssertTrue(fill(100))
        XCTAssertTrue(fill(1, []))
        XCTAssertFalse(fill(0, []))
    }

    func testAPathWithTooManyElementsIsRefusedWithoutReadingIt() {
        let limit = MetalGlassPathSDF.elementLimit
        XCTAssertTrue(fill(1, elements: limit))
        XCTAssertTrue(build(1, elements: limit))
        asked = []
        XCTAssertFalse(fill(2, elements: limit + 1))
        XCTAssertFalse(build(2, elements: limit + 1))
        XCTAssertEqual(asked, [])
    }

    func testAFieldWithoutASizeIsLeftToTheCallerAndNotRemembered() {
        XCTAssertTrue(build(1, rect: CGRect(x: 0, y: 0, width: 1, height: 100), []))
        XCTAssertTrue(build(1, rect: CGRect(x: 0, y: 0, width: 4000, height: 100), []))
        XCTAssertEqual(asked, [])
        XCTAssertFalse(build(1, rect: CGRect(x: 0, y: 0, width: 4000, height: 100), scale: 1, []))
    }

    func testAnOutlineThatCrossesItselfTooOftenIsBuiltOnlyWhenItIsMeasuredExactly() {
        let tangled = star(301, turns: 150)
        XCTAssertFalse(fill(1, tangled))
        XCTAssertTrue(build(1, tangled))
        XCTAssertFalse(build(1, rect: CGRect(x: 0, y: 0, width: 2000, height: 2000), tangled))
        XCTAssertTrue(build(2, rect: CGRect(x: 0, y: 0, width: 2000, height: 2000), star(301, turns: 1)))
    }
}
