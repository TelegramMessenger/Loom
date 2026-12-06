import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualLookAnimationTests: PixelTestCase {
    private var begin: Double { Self.thread.clock.origin + 5 }

    private func card(_ configure: (LoomCoreLayer) -> Void) -> LoomCoreLayer {
        let card = layer(CGRect(x: 40, y: 40, width: 120, height: 80), red)
        card.addSublayer(layer(CGRect(x: 0, y: 0, width: 40, height: 12), green))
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
            card.cornerRadius = presented.cornerRadius
            card.borderWidth = presented.borderWidth
            card.borderColor = presented.borderColor
            root.addSublayer(card)
        }
        XCTAssertNotNil(animated.row(100, "R"), "nothing drawn", file: file, line: line)
        assertSame(animated, still, file: file, line: line)
        return (animated, still)
    }

    func testACornerRadiusRoundsTheBackground() throws {
        try compare(at: 0.5) { $0.add(self.basic("cornerRadius", self.number(0), self.number(36)), forKey: "r") }
    }

    func testACornerRadiusClipsTheSublayers() throws {
        try compare(at: 0.6, model: { $0.masksToBounds = true }) {
            $0.add(self.basic("cornerRadius", self.number(30), self.number(0)), forKey: "r")
        }
    }

    func testABorderGrowsFromNothing() throws {
        try compare(at: 0.5, model: { $0.borderColor = self.blue }) {
            $0.add(self.basic("borderWidth", self.number(0), self.number(16)), forKey: "b")
        }
    }

    func testARoundedBorderFollowsBothItsWidthAndRadius() throws {
        try compare(at: 0.5, model: {
            $0.borderColor = self.blue
            $0.borderWidth = 4
            $0.cornerRadius = 10
        }) {
            $0.add(self.basic("borderWidth", self.number(4), self.number(20)), forKey: "b")
            $0.add(self.basic("cornerRadius", self.number(10), self.number(34)), forKey: "r")
        }
    }

    func testABorderColorBlendsItsComponents() throws {
        let (animated, still) = try compare(at: 0.5, model: {
            $0.borderColor = self.blue
            $0.borderWidth = 6
        }) {
            $0.add(self.basic("borderColor", self.blue, self.green), forKey: "c")
        }
        XCTAssertEqual(animated.green(42, 80), 128, accuracy: 2)
        XCTAssertEqual(animated.blue(42, 80), 128, accuracy: 2)
        XCTAssertEqual(animated.green(42, 80), still.green(42, 80), accuracy: 2)
    }

    func testARoundedClipAndBorderFollowAnAnimatedSize() throws {
        try compare(at: 0.5, model: {
            $0.masksToBounds = true
            $0.cornerRadius = 20
            $0.borderColor = self.blue
            $0.borderWidth = 6
        }) {
            $0.add(self.basic("bounds.size.width", self.number(120), self.number(40)), forKey: "w")
        }
    }

    func testRemovalGivesBackTheModelLook() throws {
        let image = try render(at: begin + 0.5, shownFirst: true, { root in
            let card = card {
                $0.borderColor = self.blue
                $0.borderWidth = 6
            }
            card.add(basic("cornerRadius", number(0), number(40)), forKey: "r")
            card.add(basic("borderWidth", number(6), number(30)), forKey: "b")
            root.addSublayer(card)
        }, then: { root in
            root.sublayers![0].removeAllAnimations()
        })
        let still = try render { root in
            root.addSublayer(card {
                $0.borderColor = self.blue
                $0.borderWidth = 6
            })
        }
        assertSame(image, still)
        XCTAssertEqual(image.name(40, 40), "B")
    }
}
