import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualShadowAnimationTests: PixelTestCase {
    private var begin: Double { Self.thread.clock.origin + 5 }

    private func card(_ configure: (LoomCoreLayer) -> Void) -> LoomCoreLayer {
        let card = layer(CGRect(x: 40, y: 40, width: 60, height: 80), red)
        card.shadowColor = blue
        card.shadowOpacity = 1
        card.shadowRadius = 0
        card.shadowOffset = CGSize(width: 0, height: 10)
        configure(card)
        return card
    }

    private func basic(_ keyPath: String, _ from: Any, _ to: Any) -> LoomBasicAnimation {
        let animation = LoomBasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 1
        animation.beginTime = begin
        animation.timingFunction = LoomMediaTimingFunction(name: .linear)
        return animation
    }

    private func number(_ value: Double) -> NSNumber { NSNumber(value: value) }

    @discardableResult
    private func compare(at offset: Double, model: @escaping (LoomCoreLayer) -> Void = { _ in }, file: StaticString = #filePath, line: UInt = #line, _ animate: @escaping (LoomCoreLayer) -> Void) throws -> (Image, Image) {
        var shown: LoomCoreLayer?
        let animated = try render(at: begin + offset, { root in
            let card = card(model)
            animate(card)
            root.addSublayer(card)
        }, then: { [begin] root in
            let saved = LoomTransaction.now
            LoomTransaction.now = { begin + offset }
            shown = root.sublayers![0].presentation()
            LoomTransaction.now = saved
        })
        let presented = try XCTUnwrap(shown, file: file, line: line)
        let still = try render { root in
            let card = card(model)
            card.bounds = presented.bounds
            card.shadowOpacity = presented.shadowOpacity
            card.shadowRadius = presented.shadowRadius
            card.shadowOffset = presented.shadowOffset
            card.shadowColor = presented.shadowColor
            root.addSublayer(card)
        }
        assertSame(animated, still, file: file, line: line)
        for y in stride(from: 2, to: 200, by: 4) {
            for x in stride(from: 2, to: 200, by: 4) {
                guard abs(animated.blue(x, y) - still.blue(x, y)) > 3 || abs(animated.green(x, y) - still.green(x, y)) > 3 else { continue }
                XCTFail("pixel \(x), \(y): \(animated.green(x, y)), \(animated.blue(x, y)) against \(still.green(x, y)), \(still.blue(x, y))", file: file, line: line)
                return (animated, still)
            }
        }
        return (animated, still)
    }

    func testAnOpacityFadesTheShadowIn() throws {
        let (animated, _) = try compare(at: 0.5, model: { $0.shadowOpacity = 0 }) {
            $0.add(self.basic("shadowOpacity", self.number(0), self.number(1)), forKey: "o")
        }
        XCTAssertEqual(animated.blue(70, 125), 128, accuracy: 3)
    }

    func testARadiusSoftensTheShadow() throws {
        let (animated, _) = try compare(at: 0.5, model: { $0.shadowOffset = .zero }) {
            $0.add(self.basic("shadowRadius", self.number(0), self.number(20)), forKey: "r")
        }
        XCTAssertEqual(Double(animated.blue(110, 80)) / 255, 0.137, accuracy: 0.05)
    }

    func testAnOffsetMovesTheShadow() throws {
        let (animated, _) = try compare(at: 0.5) {
            $0.add(self.basic("shadowOffset", CGSize(width: 0, height: 10), CGSize(width: 30, height: 30)), forKey: "d")
        }
        assertSpan(animated.row(130, "B"), 55...114)
    }

    func testOneOffsetComponentAnimatesAlone() throws {
        try compare(at: 0.25) {
            $0.add(self.basic("shadowOffset.height", self.number(10), self.number(50)), forKey: "h")
        }
    }

    func testAColorBlendsItsComponents() throws {
        let (animated, _) = try compare(at: 0.5) {
            $0.add(self.basic("shadowColor", self.blue, self.green), forKey: "c")
        }
        XCTAssertEqual(animated.green(70, 125), 128, accuracy: 3)
        XCTAssertEqual(animated.blue(70, 125), 128, accuracy: 3)
    }

    func testTheShadowFollowsAnAnimatedSize() throws {
        let strip: (LoomCoreLayer) -> Void = { card in
            card.backgroundColor = nil
            card.addSublayer(self.layer(CGRect(x: 0, y: 0, width: 20, height: 80), self.green))
        }
        let (animated, _) = try compare(at: 0.5, model: strip) {
            $0.add(self.basic("bounds.size.width", self.number(60), self.number(140)), forKey: "w")
        }
        assertSpan(animated.row(125, "B"), 20...39)
    }

    func testRemovalGivesBackTheModelShadow() throws {
        let image = try render(at: begin + 0.5, shownFirst: true, { root in
            let card = card { _ in }
            card.add(basic("shadowOffset", CGSize(width: 0, height: 10), CGSize(width: 40, height: 40)), forKey: "d")
            card.add(basic("shadowOpacity", number(1), number(0.2)), forKey: "o")
            root.addSublayer(card)
        }, then: { root in
            root.sublayers![0].removeAllAnimations()
        })
        assertSpan(image.column(70, "B"), 120...129)
        XCTAssertEqual(image.blue(70, 125), 255, accuracy: 3)
    }
}
